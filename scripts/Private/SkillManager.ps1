Set-StrictMode -Version Latest

if (-not (Get-Command Get-CursorGuidanceMergeResult -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'CursorGuidance.ps1')
}
if (-not (Get-Command Ensure-SkillPrerequisites -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillBootstrap.ps1')
}
if (-not (Get-Command Get-JsonMergeState -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillConfigMerge.ps1')
}

function Get-SkillCatalogModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot
    )

    $catalogPath = Join-Path $RepositoryRoot 'scripts\SkillCatalog.psd1'
    if (-not (Test-Path -LiteralPath $catalogPath -PathType Leaf)) {
        throw "Skill catalog was not found: $catalogPath"
    }

    $raw = Import-PowerShellDataFile -LiteralPath $catalogPath
    $packages = @($raw.Packages)
    $components = @($raw.Components)
    $packageById = @{}
    $componentById = @{}
    foreach ($package in $packages) {
        if ($packageById.ContainsKey($package.Id)) { throw "Duplicate package id: $($package.Id)" }
        $packageById[$package.Id] = $package
    }
    foreach ($component in $components) {
        if ($componentById.ContainsKey($component.Id)) { throw "Duplicate component id: $($component.Id)" }
        $componentById[$component.Id] = $component
    }
    foreach ($package in $packages) {
        foreach ($componentId in @($package.Components)) {
            if (-not $componentById.ContainsKey($componentId)) {
                throw "Package '$($package.Id)' references unknown component '$componentId'."
            }
        }
    }

    return [pscustomobject]@{
        Version = $raw.Version
        Packages = $packages
        Components = $components
        PackageById = $packageById
        ComponentById = $componentById
    }
}

function Get-Sha256ForBytes {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-FileSha256 {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-NormalizedTextSha256 {
    param([AllowEmptyString()][string]$Content)
    $normalized = [regex]::Replace($Content, "\r\n?", "`n").Trim()
    return Get-Sha256ForBytes -Bytes ([Text.Encoding]::UTF8.GetBytes($normalized))
}

function Get-PortableRelativePath {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Path)
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    $pathFull = [IO.Path]::GetFullPath($Path)
    if ($pathFull.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
        return $pathFull.Substring($rootFull.Length)
    }
    throw "Path '$Path' is outside root '$Root'."
}

function Get-RelativeFileManifest {
    param([Parameter(Mandatory)][string]$Root)
    $result = @{}
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $result }
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force)) {
        $relative = Get-PortableRelativePath -Root $Root -Path $file.FullName
        $relative = $relative.Replace('\', '/')
        $result[$relative] = Get-FileSha256 -Path $file.FullName
    }
    return $result
}

function Test-ManifestEqual {
    param(
        [Parameter(Mandatory)][hashtable]$Expected,
        [Parameter(Mandatory)][hashtable]$Actual
    )
    if ($Expected.Count -ne $Actual.Count) { return $false }
    foreach ($key in $Expected.Keys) {
        if (-not $Actual.ContainsKey($key) -or $Actual[$key] -ne $Expected[$key]) { return $false }
    }
    return $true
}

function Get-ManagedBlockText {
    param(
        [Parameter(Mandatory)][string]$Content,
        [Parameter(Mandatory)][string]$StartMarker,
        [Parameter(Mandatory)][string]$EndMarker
    )
    $pattern = '(?s)' + [regex]::Escape($StartMarker) + '.*?' + [regex]::Escape($EndMarker)
    $match = [regex]::Match($Content, $pattern)
    if (-not $match.Success) { return $null }
    return $match.Value.Trim()
}

function Get-GuidanceBlockState {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot)
    $sourcePath = Join-Path $RepositoryRoot $Component.Source
    $destinationPath = Join-Path $DestinationRoot $Component.Destination
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { throw "Required guidance source was not found: $sourcePath" }
    $source = [IO.File]::ReadAllText($sourcePath)
    $sourceBlock = Get-ManagedBlockText -Content $source -StartMarker $Component.StartMarker -EndMarker $Component.EndMarker
    $sourceStarts = [regex]::Matches($source, [regex]::Escape($Component.StartMarker)).Count
    $sourceEnds = [regex]::Matches($source, [regex]::Escape($Component.EndMarker)).Count
    if ($sourceStarts -ne 1 -or $sourceEnds -ne 1 -or $null -eq $sourceBlock) { throw "Source guidance markers are malformed: $($Component.Id)" }
    if (-not (Test-Path -LiteralPath $destinationPath -PathType Leaf)) { return [pscustomobject]@{ State = 'NotInstalled'; Path = $destinationPath } }
    $existing = [IO.File]::ReadAllText($destinationPath)
    $starts = [regex]::Matches($existing, [regex]::Escape($Component.StartMarker)).Count
    $ends = [regex]::Matches($existing, [regex]::Escape($Component.EndMarker)).Count
    if ($starts -eq 0 -and $ends -eq 0) {
        return [pscustomobject]@{ State = 'NotInstalled'; Path = $destinationPath; ExistingContent = $existing }
    }
    if ($starts -ne 1 -or $ends -ne 1) { return [pscustomobject]@{ State = 'Corrupt'; Path = $destinationPath } }
    $existingBlock = Get-ManagedBlockText -Content $existing -StartMarker $Component.StartMarker -EndMarker $Component.EndMarker
    $state = if ((Get-NormalizedTextSha256 $existingBlock) -eq (Get-NormalizedTextSha256 $sourceBlock)) { 'Installed' } else { 'Changed' }
    return [pscustomobject]@{ State = $state; Path = $destinationPath; SourceContent = $source; ExistingContent = $existing; SourceBlock = $sourceBlock; ExistingBlock = $existingBlock }
}

function Get-SkillComponentState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Component,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot
    )
    switch ($Component.Kind) {
        'GuidanceBlock' { return Get-GuidanceBlockState -Component $Component -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot }
        'Directory' {
            $source = Join-Path $RepositoryRoot $Component.Source
            $destination = Join-Path $DestinationRoot $Component.Destination
            if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "Required source directory was not found: $source" }
            if (-not (Test-Path -LiteralPath $destination -PathType Container)) { return [pscustomobject]@{ State = 'NotInstalled'; Path = $destination } }
            $expected = Get-RelativeFileManifest -Root $source
            $actual = Get-RelativeFileManifest -Root $destination
            $state = if (Test-ManifestEqual -Expected $expected -Actual $actual) { 'Installed' } else { 'Changed' }
            return [pscustomobject]@{ State = $state; Path = $destination; Expected = $expected; Actual = $actual }
        }
        'File' {
            $source = Join-Path $RepositoryRoot $Component.Source
            $destination = Join-Path $DestinationRoot $Component.Destination
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Required source file was not found: $source" }
            if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) { return [pscustomobject]@{ State = 'NotInstalled'; Path = $destination } }
            $state = if ((Get-FileSha256 $source) -eq (Get-FileSha256 $destination)) { 'Installed' } else { 'Changed' }
            return [pscustomobject]@{ State = $state; Path = $destination }
        }
        'PublishedDirectory' {
            $destination = Join-Path $DestinationRoot $Component.Destination
            if (-not (Test-Path -LiteralPath $destination -PathType Container)) { return [pscustomobject]@{ State = 'NotInstalled'; Path = $destination } }
            $requiredMissing = @($Component.RequiredFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $destination $_) -PathType Leaf) })
            if ($requiredMissing.Count -gt 0) { return [pscustomobject]@{ State = 'Partial'; Path = $destination; Missing = $requiredMissing } }
            $manifestPath = Join-Path $destination $Component.ManifestName
            if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return [pscustomobject]@{ State = 'Legacy'; Path = $destination } }
            try { $manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json } catch { return [pscustomobject]@{ State = 'Corrupt'; Path = $destination } }
            $expected = @{}
            foreach ($entry in @($manifest.Files)) { $expected[$entry.Path] = $entry.Sha256.ToLowerInvariant() }
            $actual = Get-RelativeFileManifest -Root $destination
            $actual.Remove($Component.ManifestName)
            $state = if (Test-ManifestEqual -Expected $expected -Actual $actual) { 'Installed' } else { 'Changed' }
            return [pscustomobject]@{ State = $state; Path = $destination; Manifest = $manifest; Expected = $expected; Actual = $actual }
        }
        'JsonMerge' { return Get-JsonMergeState -Component $Component -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot }
        'TomlTableMerge' { return Get-TomlTableMergeState -Component $Component -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot }
        default { throw "Unsupported catalog component kind: $($Component.Kind)" }
    }
}

function Get-SkillPackageState {
    param([Parameter(Mandatory)][hashtable]$Package, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot)
    $states = foreach ($id in @($Package.Components)) {
        $component = $Catalog.ComponentById[$id]
        [pscustomobject]@{ Component = $component; Result = Get-SkillComponentState -Component $component -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot }
    }
    $stateNames = @($states.Result.State)
    $state = if (@($stateNames | Where-Object { $_ -eq 'Corrupt' }).Count) { 'Corrupt' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Changed' -or $_ -eq 'Partial' }).Count) { 'Changed' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Legacy' }).Count) { 'Legacy' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Installed' }).Count -eq $stateNames.Count) { 'Installed' }
        else { 'NotInstalled' }
    return [pscustomobject]@{ Package = $Package; State = $state; Components = @($states) }
}

function Get-SelectedComponentIds {
    param([Parameter(Mandatory)][string[]]$PackageIds, [Parameter(Mandatory)]$Catalog)
    $seen = @{}
    foreach ($packageId in $PackageIds) {
        if (-not $Catalog.PackageById.ContainsKey($packageId)) { throw "Unknown Skill ID: $packageId" }
        foreach ($componentId in @($Catalog.PackageById[$packageId].Components)) { $seen[$componentId] = $true }
    }
    return @($seen.Keys)
}

function Backup-SkillPath {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$DestinationRoot, [Parameter(Mandatory)][string]$BackupRoot, [Parameter(Mandatory)][hashtable]$Context, [switch]$NoBackup)
    if ($NoBackup -or -not (Test-Path -LiteralPath $Path) -or $Context.ContainsKey($Path)) { return }
    $relative = Get-PortableRelativePath -Root $DestinationRoot -Path $Path
    $backupPath = Join-Path $BackupRoot $relative
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backupPath) | Out-Null
    Copy-Item -LiteralPath $Path -Destination $backupPath -Recurse -Force
    $Context[$Path] = $true
}

function Copy-DirectoryContents {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination)
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $Source -Force)) {
        Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse -Force
    }
}

function Remove-ManagedDirectoryContents {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][hashtable]$ExpectedManifest, [switch]$IncludeManifest)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return }
    foreach ($relative in @($ExpectedManifest.Keys)) {
        $target = Join-Path $Path ($relative.Replace('/', '\'))
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force -Recurse }
    }
    if ($IncludeManifest) {
        $manifest = Join-Path $Path '.ai-skills-manifest.json'
        if (Test-Path -LiteralPath $manifest) { Remove-Item -LiteralPath $manifest -Force }
    }
}

function Publish-DelegateTools {
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][hashtable]$Component)
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'dotnet SDK 10 is required to publish CursorDelegate.' }
    if (-not ((& dotnet --list-sdks) -match '^10\.')) { throw 'dotnet SDK 10 is required to publish CursorDelegate.' }
    if (-not ((& dotnet --list-runtimes) -match '^Microsoft\.WindowsDesktop\.App 10\.')) { throw '.NET 10 Windows Desktop Runtime is required to run CursorDelegate.Progress.' }
    $staging = Join-Path ([IO.Path]::GetTempPath()) ('cursor-delegate-publish-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Force -Path $staging | Out-Null
        foreach ($project in @($Component.Projects)) {
            $projectPath = Join-Path $RepositoryRoot $project
            & dotnet publish $projectPath -c Release -r win-x64 --self-contained false -o $staging --nologo
            if ($LASTEXITCODE -ne 0) { throw "CursorDelegate publish failed with exit code $LASTEXITCODE." }
        }
        $manifestEntries = foreach ($file in @(Get-ChildItem -LiteralPath $staging -File -Recurse -Force)) {
            [pscustomobject]@{ Path = (Get-PortableRelativePath -Root $staging -Path $file.FullName).Replace('\', '/'); Sha256 = Get-FileSha256 $file.FullName }
        }
        if (Test-Path -LiteralPath $Destination) { Remove-ManagedDirectoryContents -Path $Destination -ExpectedManifest (Get-RelativeFileManifest -Root $staging) }
        Copy-DirectoryContents -Source $staging -Destination $Destination
        $manifest = [pscustomobject]@{ Version = 1; ComponentId = $Component.Id; Files = @($manifestEntries) }
        $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Destination $Component.ManifestName) -Encoding utf8
    }
    finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    }
}

function Merge-GuidanceComponent {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)]$State, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot)
    $source = [IO.File]::ReadAllText((Join-Path $RepositoryRoot $Component.Source))
    $destination = $State.Path
    $exists = Test-Path -LiteralPath $destination -PathType Leaf
    $existing = if ($exists) { [IO.File]::ReadAllText($destination) } else { '' }
    $merge = Get-ManagedGuidanceMergeResult -SourceContent $source -ExistingContent $existing -DestinationExists $exists -StartMarker $Component.StartMarker -EndMarker $Component.EndMarker
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
    [IO.File]::WriteAllText($destination, $merge.Content, [Text.UTF8Encoding]::new($false))
}

function Remove-GuidanceComponent {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)][string]$Path)
    $content = [IO.File]::ReadAllText($Path)
    $pattern = '(?s)' + [regex]::Escape($Component.StartMarker) + '.*?' + [regex]::Escape($Component.EndMarker)
    $updated = [regex]::Replace($content, $pattern, '', 1).Trim()
    if ([string]::IsNullOrWhiteSpace($updated)) { Remove-Item -LiteralPath $Path -Force } else { [IO.File]::WriteAllText($Path, $updated + [Environment]::NewLine, [Text.UTF8Encoding]::new($false)) }
}

function Test-ComponentIsShared {
    param([Parameter(Mandatory)][string]$ComponentId, [Parameter(Mandatory)][string[]]$SelectedPackageIds, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot)
    foreach ($package in @($Catalog.Packages | Where-Object { $SelectedPackageIds -notcontains $_.Id -and $_.Components -contains $ComponentId })) {
        $state = Get-SkillPackageState -Package $package -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot
        if ($state.State -ne 'NotInstalled') { return $true }
    }
    return $false
}

function Remove-SkillComponentContent {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)]$Result)
    if ($Component.Kind -eq 'GuidanceBlock') {
        if ($Result.State -ne 'Corrupt') {
            Remove-GuidanceComponent -Component $Component -Path $Result.Path
        }
        return
    }

    if ($Component.Kind -eq 'JsonMerge') {
        Remove-JsonMergeComponent -Component $Component -Result $Result
        return
    }

    if ($Component.Kind -eq 'TomlTableMerge') {
        Remove-TomlTableMergeComponent -Component $Component -Result $Result
        return
    }

    if ($Component.Kind -eq 'File') {
        Remove-Item -LiteralPath $Result.Path -Force
        return
    }

    $expected = @{}
    if ($Result.PSObject.Properties.Name -contains 'Expected') {
        $expected = $Result.Expected
    }
    if ($Component.Kind -eq 'Directory') {
        Remove-ManagedDirectoryContents -Path $Result.Path -ExpectedManifest $expected
    }
    elseif ($Component.Kind -eq 'PublishedDirectory') {
        if ($Result.State -eq 'Legacy') {
            foreach ($file in @($Component.RequiredFiles)) {
                $target = Join-Path $Result.Path $file
                if (Test-Path -LiteralPath $target) {
                    Remove-Item -LiteralPath $target -Force
                }
            }
        }
        else {
            Remove-ManagedDirectoryContents -Path $Result.Path -ExpectedManifest $expected -IncludeManifest
        }
    }

    if (Test-Path -LiteralPath $Result.Path -PathType Container) {
        $remaining = @(Get-ChildItem -LiteralPath $Result.Path -Force -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) {
            Remove-Item -LiteralPath $Result.Path -Force
        }
    }
}

function Install-SkillComponentContent {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)]$Result, [Parameter(Mandatory)][string]$RepositoryRoot)
    if ($Component.Kind -eq 'GuidanceBlock') {
        Merge-GuidanceComponent -Component $Component -State $Result -RepositoryRoot $RepositoryRoot -DestinationRoot (Split-Path -Parent (Split-Path -Parent $Result.Path))
        return
    }

    if ($Component.Kind -eq 'JsonMerge') {
        Install-JsonMergeComponent -Component $Component -Result $Result -RepositoryRoot $RepositoryRoot
        return
    }

    if ($Component.Kind -eq 'TomlTableMerge') {
        Install-TomlTableMergeComponent -Component $Component -Result $Result -RepositoryRoot $RepositoryRoot
        return
    }

    if ($Component.Kind -eq 'File') {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Result.Path) | Out-Null
        Copy-Item -LiteralPath (Join-Path $RepositoryRoot $Component.Source) -Destination $Result.Path -Force
        return
    }

    if ($Component.Kind -eq 'Directory') {
        $expected = @{}
        if ($Result.PSObject.Properties.Name -contains 'Expected') {
            $expected = $Result.Expected
        }
        if (Test-Path -LiteralPath $Result.Path) {
            Remove-ManagedDirectoryContents -Path $Result.Path -ExpectedManifest $expected
        }
        Copy-DirectoryContents -Source (Join-Path $RepositoryRoot $Component.Source) -Destination $Result.Path
        return
    }

    if ($Component.Kind -eq 'PublishedDirectory') {
        Publish-DelegateTools -RepositoryRoot $RepositoryRoot -Destination $Result.Path -Component $Component
        return
    }
    throw "Unsupported catalog component kind: $($Component.Kind)"
}

function Test-PackageHasPreferInstaller {
    param([Parameter(Mandatory)]$Package, [Parameter(Mandatory)][string]$InstallerName)
    if ($Package -is [hashtable]) {
        return ($Package.ContainsKey('PreferInstaller') -and [string]$Package.PreferInstaller -eq $InstallerName)
    }
    return (($Package.PSObject.Properties.Name -contains 'PreferInstaller') -and [string]$Package.PreferInstaller -eq $InstallerName)
}

function Invoke-SkillManagerOperation {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][ValidateSet('Install', 'Reinstall', 'Uninstall')][string]$Action,
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot,
        [switch]$Force,
        [switch]$PromptForForce,
        [switch]$NoBackup,
        [switch]$SkipBootstrap
    )
    $catalog = Get-SkillCatalogModel -RepositoryRoot $RepositoryRoot
    $destinationRoot = [IO.Path]::GetFullPath($DestinationRoot)

    if ($Action -eq 'Install' -or $Action -eq 'Reinstall') {
        Ensure-SkillPrerequisites -PackageIds $PackageIds -Catalog $catalog -SkipBootstrap:$SkipBootstrap
    }

    $packageStates = @()
    foreach ($id in $PackageIds) {
        $package = $catalog.PackageById[$id]
        $packageStates += Get-SkillPackageState -Package $package -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot
    }

    $backupRoot = Join-Path $destinationRoot ('.codex\backups\ai_skills\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $backupContext = @{}
    $processedComponentIds = @{}
    $installerSucceededByPackage = @{}

    $modifiedEntries = @()
    foreach ($packageState in $packageStates) {
        foreach ($entry in $packageState.Components) {
            $state = $entry.Result.State
            $isModified = ($state -eq 'Changed') -or ($state -eq 'Corrupt') -or ($state -eq 'Partial')
            if ($isModified) {
                $modifiedEntries += [pscustomobject]@{
                    Component = $entry.Component.DisplayName
                    State = $state
                    Path = $entry.Result.Path
                }
            }
        }
    }

    if (($modifiedEntries.Count -gt 0) -and (-not $Force)) {
        if (-not $PromptForForce) {
            $first = $modifiedEntries[0]
            throw "$($first.Component) is $($first.State). Use -Force only after reviewing the target: $($first.Path)"
        }

        Write-Host '差分のある管理対象が検出されました:' -ForegroundColor Yellow
        foreach ($modified in $modifiedEntries) {
            Write-Host ("  {0}: {1} ({2})" -f $modified.Component, $modified.State, $modified.Path) -ForegroundColor Yellow
        }

        $forceConfirmation = Read-Host '差分をバックアップしてForceで上書きしますか？ [y/N]'
        if ($forceConfirmation -notmatch '^(y|yes)$') {
            Write-Host 'Canceled.'
            return
        }

        $Force = $true
    }

    foreach ($packageState in $packageStates) {
        Write-Host ("{0}: {1} [{2}]" -f $packageState.Package.DisplayName, $packageState.State, $Action)
        $preferInstallerOk = $false
        if (($Action -eq 'Install' -or $Action -eq 'Reinstall') -and (Test-PackageHasPreferInstaller -Package $packageState.Package -InstallerName 'CodeGraph')) {
            try {
                $preferInstallerOk = [bool](Invoke-CodeGraphOfficialInstaller)
                if ($preferInstallerOk) {
                    Write-Host '  CodeGraph official installer succeeded; managed MCP merge components that declare SkipIfInstallerSucceeded will be skipped.'
                }
            }
            catch {
                Write-Host ("  CodeGraph official installer failed; falling back to templates. {0}" -f $_.Exception.Message) -ForegroundColor Yellow
                $preferInstallerOk = $false
            }
        }
        $installerSucceededByPackage[$packageState.Package.Id] = $preferInstallerOk

        foreach ($entry in $packageState.Components) {
            $component = $entry.Component
            if ($processedComponentIds.ContainsKey($component.Id)) {
                continue
            }

            $result = $entry.Result
            $state = $result.State
            $shouldChange = $true
            if ($Action -eq 'Install') {
                $shouldChange = ($state -ne 'Installed') -and ($state -ne 'Legacy')
            }
            elseif ($Action -eq 'Uninstall') {
                $shouldChange = $state -ne 'NotInstalled'
            }

            $skipForInstaller = $false
            if (($Action -eq 'Install' -or $Action -eq 'Reinstall') -and $preferInstallerOk -and $component.ContainsKey('SkipIfInstallerSucceeded') -and [bool]$component.SkipIfInstallerSucceeded) {
                $skipForInstaller = $true
                $shouldChange = $false
            }

            if (-not $shouldChange) {
                if ($skipForInstaller) {
                    Write-Host "  skip $($component.DisplayName) (official installer)"
                }
                else {
                    Write-Host "  skip $($component.DisplayName) ($state)"
                }
                $processedComponentIds[$component.Id] = $true
                continue
            }

            if ($Action -eq 'Uninstall') {
                $shared = Test-ComponentIsShared -ComponentId $component.Id -SelectedPackageIds $PackageIds -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot
                if ($shared) {
                    Write-Host "  keep shared dependency $($component.DisplayName)"
                    $processedComponentIds[$component.Id] = $true
                    continue
                }
            }

            $verb = 'Update'
            if ($Action -eq 'Uninstall') {
                $verb = 'Remove'
            }
            $targetDescription = "$verb $($component.DisplayName)"
            if (-not $PSCmdlet.ShouldProcess($result.Path, $targetDescription)) {
                $processedComponentIds[$component.Id] = $true
                continue
            }

            Backup-SkillPath -Path $result.Path -DestinationRoot $destinationRoot -BackupRoot $backupRoot -Context $backupContext -NoBackup:$NoBackup
            if ($Action -eq 'Uninstall') {
                Remove-SkillComponentContent -Component $component -Result $result
            }
            else {
                Install-SkillComponentContent -Component $component -Result $result -RepositoryRoot $RepositoryRoot
            }
            $processedComponentIds[$component.Id] = $true
        }
    }

    if (($backupContext.Count -gt 0) -and (-not $NoBackup)) {
        Write-Host "Backup created: $backupRoot"
    }
}

function Get-SkillPackageRows {
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [string[]]$SelectedIds = @())
    foreach ($package in @($Catalog.Packages)) {
        $state = Get-SkillPackageState -Package $package -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot
        [pscustomobject]@{ Package = $package; State = $state.State; Selected = $SelectedIds -contains $package.Id }
    }
}

function Invoke-SkillManagerInteractive {
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [switch]$Force, [switch]$NoBackup, [switch]$SkipBootstrap)
    $catalog = Get-SkillCatalogModel -RepositoryRoot $RepositoryRoot
    $selected = [Collections.Generic.HashSet[string]]::new()
    $cursor = 0
    $action = $null
    while ($true) {
        Clear-Host
        $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -SelectedIds @($selected))
        Write-Host 'Skill Manager  (Up/Down move, Space select, I install, R reinstall, U uninstall, Enter execute, Q quit)' -ForegroundColor Cyan
        if ($action) { Write-Host "Pending action: $action (press Enter to execute)" -ForegroundColor Yellow }
        Write-Host ''
        for ($index = 0; $index -lt $rows.Count; $index++) {
            $row = $rows[$index]
            $mark = if ($row.Selected) { 'x' } else { ' ' }
            $prefix = if ($index -eq $cursor) { '>' } else { ' ' }
            Write-Host ("{0} [{1}] {2,-34} {3,-12} ({4})" -f $prefix, $mark, $row.Package.DisplayName, $row.State, $row.Package.Tool)
        }
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'UpArrow' { $cursor = [Math]::Max(0, $cursor - 1) }
            'DownArrow' { $cursor = [Math]::Min($rows.Count - 1, $cursor + 1) }
            'Spacebar' { if ($selected.Contains($rows[$cursor].Package.Id)) { [void]$selected.Remove($rows[$cursor].Package.Id) } else { [void]$selected.Add($rows[$cursor].Package.Id) } }
            'I' { $action = 'Install' }
            'R' { $action = 'Reinstall' }
            'U' { $action = 'Uninstall' }
            'Enter' { if ($selected.Count -eq 0) { [void]$selected.Add($rows[$cursor].Package.Id) }; $action = if ($action) { $action } else { 'Install' } }
            'Q' { return }
        }
        if ($key.Key -eq 'Enter' -and $null -ne $action) {
            Clear-Host
            $ids = @($selected)
            Write-Host "Action: $action" -ForegroundColor Cyan
            Write-Host ('Packages: ' + ($ids -join ', '))
            Write-Host 'Dependencies: ' + ((Get-SelectedComponentIds -PackageIds $ids -Catalog $catalog | ForEach-Object { $catalog.ComponentById[$_].DisplayName }) -join ', ')
            if ($action -eq 'Install' -or $action -eq 'Reinstall') {
                $selectedPrereqs = @(Get-SelectedPackagePrerequisites -PackageIds $ids -Catalog $catalog)
                if ($selectedPrereqs.Count -gt 0) {
                    $prereqPlan = @(Get-PrerequisiteInstallPlan -Prerequisites $selectedPrereqs)
                    if ($prereqPlan.Count -gt 0) {
                        Write-Host 'Missing prerequisites (will install unless -SkipBootstrap):' -ForegroundColor Yellow
                        foreach ($item in $prereqPlan) {
                            Write-Host ("  {0}: {1}" -f $item.DisplayName, $item.Method) -ForegroundColor Yellow
                        }
                    }
                }
            }
            $confirmation = Read-Host 'Execute? [y/N]'
            if ($confirmation -match '^(y|yes)$') {
                Invoke-SkillManagerOperation -Action $action -PackageIds $ids -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Force:$Force -PromptForForce -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap
            }
            else { Write-Host 'Canceled.' }
            [void](Read-Host 'Press Enter to continue')
            $action = $null
        }
    }
}
