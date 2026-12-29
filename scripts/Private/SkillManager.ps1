Set-StrictMode -Version Latest

if (-not (Get-Command Get-ManagedGuidanceMergeResult -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'CursorGuidance.ps1')
}
if (-not (Get-Command Ensure-SkillPrerequisites -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillBootstrap.ps1')
}
if (-not (Get-Command Get-JsonMergeState -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillConfigMerge.ps1')
}
if (-not (Get-Command Write-SkillNextStepsChecklist -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillNextSteps.ps1')
}
if (-not (Get-Command Get-SkillCatalogModel -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SkillCatalogLoader.ps1')
}
if (-not (Get-Command New-SkillConsoleRenderer -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ConsoleRenderer.ps1')
}
if (-not (Get-Command Initialize-BrowserReaderRuntime -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'BrowserReaderSetup.ps1')
}
if (-not (Get-Command Protect-McpPlaintextSecrets -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SecretProtection.ps1')
}
if (-not (Get-Command Invoke-AiAppShutdownPrompt -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'AiAppProcessManager.ps1')
}
. (Join-Path $PSScriptRoot '../../tools/AiPeerReview/ReviewSettings.ps1')
. (Join-Path $PSScriptRoot 'AiPeerReviewBootstrap.ps1')

function Get-Sha256ForBytes {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-FileSha256 {
    param([Parameter(Mandatory)][string]$Path)
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
        $stream.Dispose()
    }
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
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$IgnoreFiles = @()
    )
    $result = @{}
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $result }
    $ignored = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($ignore in @($IgnoreFiles)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$ignore)) {
            [void]$ignored.Add(([string]$ignore).Replace('\', '/'))
        }
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force)) {
        $relative = Get-PortableRelativePath -Root $Root -Path $file.FullName
        $relative = $relative.Replace('\', '/')
        if ($ignored.Contains($relative)) { continue }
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
            $ignoreFiles = if ($Component.ContainsKey('IgnoreFiles')) { @($Component.IgnoreFiles) } else { @() }
            $expected = Get-RelativeFileManifest -Root $source -IgnoreFiles $ignoreFiles
            $actual = Get-RelativeFileManifest -Root $destination -IgnoreFiles $ignoreFiles
            $state = if (Test-ManifestEqual -Expected $expected -Actual $actual) { 'Installed' } else { 'Changed' }
            if (($state -eq 'Installed') -and $Component.ContainsKey('RequireBrowserReaderRuntime') -and [bool]$Component.RequireBrowserReaderRuntime) {
                if (-not (Test-BrowserReaderRuntimeConfigValid -DestinationRoot $DestinationRoot)) {
                    $state = 'MissingRuntime'
                }
            }
            $reviewer = if ($Component.ContainsKey('ReviewSource')) {
                Get-AiPeerReviewSetting -Source $Component.ReviewSource -SkillDirectory $destination
            }
            if ($state -eq 'Installed' -and $Component.ContainsKey('ReviewSource') -and -not $reviewer) {
                $state = 'MissingRuntime'
            }
            return [pscustomobject]@{ State = $state; Path = $destination; Expected = $expected; Actual = $actual; Reviewer = $reviewer }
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
    param([Parameter(Mandatory)][hashtable]$Package, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    $componentIds = @(Get-SkillPackageComponentIds -Package $Package -Target $Target)
    if ($componentIds.Count -eq 0) {
        return [pscustomobject]@{ Package = $Package; State = 'NotInstalled'; Components = @() }
    }
    $states = foreach ($id in $componentIds) {
        $component = $Catalog.ComponentById[$id]
        [pscustomobject]@{ Component = $component; Result = Get-SkillComponentState -Component $component -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot }
    }
    $stateNames = @($states.Result.State)
    $ownStates = @($states | Where-Object { -not $Catalog.SharedComponentIds.Contains([string]$_.Component.Id) })
    $allOwnNotInstalled = ($ownStates.Count -gt 0) -and (@($ownStates | Where-Object { $_.Result.State -ne 'NotInstalled' }).Count -eq 0)
    $state = if (@($stateNames | Where-Object { $_ -eq 'Corrupt' }).Count) { 'Corrupt' }
        elseif ($allOwnNotInstalled) { 'NotInstalled' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Changed' -or $_ -eq 'Partial' -or $_ -eq 'MissingRuntime' }).Count) { 'Changed' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Legacy' }).Count) { 'Legacy' }
        elseif (@($stateNames | Where-Object { $_ -eq 'Installed' }).Count -eq $stateNames.Count) { 'Installed' }
        else { 'NotInstalled' }
    return [pscustomobject]@{ Package = $Package; State = $state; Components = @($states) }
}

function Get-SkillPackageComponentIds {
    param([Parameter(Mandatory)][hashtable]$Package, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    if ([string]::IsNullOrWhiteSpace($Target)) {
        if ($Package.ContainsKey('LegacyComponents')) { return @($Package.LegacyComponents) }
        return @($Package.Components)
    }
    if ($Package.ContainsKey('TargetComponents') -and $Package.TargetComponents.ContainsKey($Target)) {
        return @($Package.TargetComponents[$Target])
    }
    if ([string]$Package.Tool -eq $Target) { return @($Package.Components) }
    return @()
}

function Test-SkillPackageSupportsTarget {
    param([Parameter(Mandatory)][hashtable]$Package, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    if ([string]::IsNullOrWhiteSpace($Target)) { return $true }
    return @(Get-SkillPackageComponentIds -Package $Package -Target $Target).Count -gt 0
}

function Get-SelectedComponentIds {
    param([Parameter(Mandatory)][string[]]$PackageIds, [Parameter(Mandatory)]$Catalog, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    $seen = @{}
    foreach ($packageId in $PackageIds) {
        if (-not $Catalog.PackageById.ContainsKey($packageId)) { throw "Unknown Skill ID: $packageId" }
        foreach ($componentId in @(Get-SkillPackageComponentIds -Package $Catalog.PackageById[$packageId] -Target $Target)) { $seen[$componentId] = $true }
    }
    return @($seen.Keys)
}

function Get-SkillPackageDescendantIds {
    param([Parameter(Mandatory)][string]$PackageId, [Parameter(Mandatory)]$Rows)
    $result = [Collections.Generic.List[string]]::new()
    foreach ($row in @($Rows)) {
        if ((Get-SkillPackageParentId -Package $row.Package) -eq $PackageId) {
            $result.Add([string]$row.Package.Id)
            foreach ($descendantId in @(Get-SkillPackageDescendantIds -PackageId $row.Package.Id -Rows $Rows)) {
                $result.Add($descendantId)
            }
        }
    }
    return $result.ToArray()
}

function Get-SkillPackageBaselineMark {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$State)
    if ($State -eq 'NotInstalled') { return 'Absent' }
    return 'KeepOrInstall'
}

function New-SkillPackageMarkMap {
    param([Parameter(Mandatory)]$Rows)
    $marks = @{}
    foreach ($row in @($Rows)) {
        $marks[[string]$row.Package.Id] = Get-SkillPackageBaselineMark -State ([string]$row.State)
    }
    return $marks
}

function Copy-SkillPackageMarkMap {
    param([Parameter(Mandatory)]$Marks)
    $copy = @{}
    foreach ($key in @($Marks.Keys)) {
        $copy[$key] = [string]$Marks[$key]
    }
    return $copy
}

function Get-SkillPackageMarkChar {
    param([Parameter(Mandatory)][ValidateSet('KeepOrInstall', 'Absent', 'Reinstall')][string]$Mark)
    switch ($Mark) {
        'KeepOrInstall' { return '*' }
        'Reinstall' { return 'R' }
        default { return ' ' }
    }
}

function Get-SkillPackageDesiredChanges {
    param(
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)]$Marks,
        [Parameter(Mandatory)]$Baseline
    )

    $installIds = [Collections.Generic.List[string]]::new()
    $uninstallIds = [Collections.Generic.List[string]]::new()
    $reinstallIds = [Collections.Generic.List[string]]::new()
    $namesById = @{}
    foreach ($row in @($Rows)) {
        $packageId = [string]$row.Package.Id
        $namesById[$packageId] = [string]$row.Package.DisplayName
        $current = [string]$Marks[$packageId]
        $base = [string]$Baseline[$packageId]
        if ($current -eq 'Absent' -and $base -ne 'Absent') {
            $uninstallIds.Add($packageId)
        }
        elseif ($current -eq 'KeepOrInstall' -and $base -eq 'Absent') {
            $installIds.Add($packageId)
        }
        elseif ($current -eq 'Reinstall') {
            if ($base -eq 'Absent') { $installIds.Add($packageId) }
            else { $reinstallIds.Add($packageId) }
        }
    }

    $parts = [Collections.Generic.List[string]]::new()
    if ($installIds.Count -gt 0) {
        $parts.Add('Install ' + (($installIds | ForEach-Object { $namesById[$_] }) -join ', '))
    }
    if ($uninstallIds.Count -gt 0) {
        $parts.Add('Uninstall ' + (($uninstallIds | ForEach-Object { $namesById[$_] }) -join ', '))
    }
    if ($reinstallIds.Count -gt 0) {
        $parts.Add('Reinstall ' + (($reinstallIds | ForEach-Object { $namesById[$_] }) -join ', '))
    }

    $summary = if ($parts.Count -eq 0) { 'Changes: (none)' } else { 'Changes: ' + ($parts -join ' | ') }
    return [pscustomobject]@{
        InstallIds = $installIds.ToArray()
        UninstallIds = $uninstallIds.ToArray()
        ReinstallIds = $reinstallIds.ToArray()
        Summary = $summary
        HasChanges = ($parts.Count -gt 0)
    }
}

function Set-SkillPackageSelection {
    param(
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Marks,
        [Parameter(Mandatory)]$Baseline,
        [Parameter(Mandatory)][bool]$Select
    )

    $row = $Rows[$Cursor]
    $packageId = [string]$row.Package.Id
    if ($Select) {
        $descendants = @(Get-SkillPackageDescendantIds -PackageId $packageId -Rows $Rows)
        foreach ($childId in $descendants) {
            $Marks[$childId] = [string]$Baseline[$childId]
        }

        $current = $row
        while ($null -ne $current) {
            $currentId = [string]$current.Package.Id
            if ([string]$Marks[$currentId] -ne 'Reinstall') {
                $Marks[$currentId] = 'KeepOrInstall'
            }
            $parentId = Get-SkillPackageParentId -Package $current.Package
            if ([string]::IsNullOrWhiteSpace($parentId)) { break }
            $current = @($Rows | Where-Object { [string]$_.Package.Id -eq $parentId }) | Select-Object -First 1
            if ($null -eq $current) { throw "Package '$packageId' references missing parent '$parentId'." }
        }
        return [pscustomobject]@{ Message = $null }
    }

    $Marks[$packageId] = 'Absent'
    $removedChildren = @(Get-SkillPackageDescendantIds -PackageId $packageId -Rows $Rows)
    foreach ($childId in $removedChildren) { $Marks[$childId] = 'Absent' }
    $message = if ($removedChildren.Count -gt 0) {
        "Deselected dependent add-on(s): $($removedChildren -join ', ')"
    }
    else { $null }
    return [pscustomobject]@{ Message = $message }
}

function Set-SkillPackageReinstallMark {
    param(
        [Parameter(Mandatory)]$Rows,
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)]$Marks
    )

    $row = $Rows[$Cursor]
    $packageId = [string]$row.Package.Id
    if ([string]$row.State -eq 'NotInstalled') {
        return [pscustomobject]@{ Message = "Cannot reinstall '$packageId' because it is not installed." }
    }
    if ([string]$Marks[$packageId] -eq 'Absent') {
        return [pscustomobject]@{ Message = "Check '$packageId' before marking reinstall." }
    }
    if ([string]$Marks[$packageId] -eq 'Reinstall') {
        $Marks[$packageId] = 'KeepOrInstall'
    }
    else {
        $Marks[$packageId] = 'Reinstall'
    }
    return [pscustomobject]@{ Message = $null }
}

function Get-SkillPackageUninstallPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot
    )

    $selected = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($packageId in @($PackageIds)) {
        if (-not $Catalog.PackageById.ContainsKey($packageId)) { throw "Unknown Skill ID: $packageId" }
        [void]$selected.Add($packageId)
    }

    foreach ($package in @($Catalog.Packages)) {
        $packageId = [string]$package.Id
        if ($selected.Contains($packageId)) { continue }
        $requires = @(Get-SkillPackageRequires -Package $package)
        $blockingParent = @($PackageIds | Where-Object { $requires -contains $_ }) | Select-Object -First 1
        if ($null -eq $blockingParent) { continue }

        [void](Ensure-SkillCatalogPackageLoaded -Catalog $Catalog -RepositoryRoot $RepositoryRoot -PackageId $packageId)
        $state = Get-SkillPackageState -Package $Catalog.PackageById[$packageId] -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot
        if ($state.State -ne 'NotInstalled') {
            throw "Cannot uninstall '$blockingParent' because '$packageId' is still installed ($($state.State)). Uninstall the dependent package first."
        }
    }

    $ordered = [Collections.Generic.List[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    function Add-SkillUninstallPackage {
        param([Parameter(Mandatory)][string]$PackageId)
        if ($visited.Contains($PackageId)) { return }
        foreach ($dependentId in @($PackageIds)) {
            if ($dependentId -eq $PackageId) { continue }
            $dependent = $Catalog.PackageById[$dependentId]
            if (@(Get-SkillPackageRequires -Package $dependent) -contains $PackageId) {
                Add-SkillUninstallPackage -PackageId $dependentId
            }
        }
        [void]$visited.Add($PackageId)
        $ordered.Add($PackageId)
    }

    foreach ($packageId in @($PackageIds)) { Add-SkillUninstallPackage -PackageId $packageId }
    return $ordered.ToArray()
}

function Resolve-SkillPackageOperationPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Install', 'Reinstall', 'Uninstall')][string]$Action,
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot
    )

    if ($Action -eq 'Install' -or $Action -eq 'Reinstall') {
        return @(Get-SkillPackageInstallPlan -PackageIds $PackageIds -Catalog $Catalog -RepositoryRoot $RepositoryRoot)
    }
    return @(Get-SkillPackageUninstallPlan -PackageIds $PackageIds -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot)
}

function Backup-SkillPath {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$DestinationRoot, [Parameter(Mandatory)][string]$BackupRoot, [Parameter(Mandatory)][hashtable]$Context, [switch]$NoBackup)
    if ($NoBackup -or -not (Test-Path -LiteralPath $Path) -or $Context.ContainsKey($Path)) { return }
    if (Test-PathContainsPlaintextSecret -Path $Path) {
        # 平文シークレットを永続バックアップへ複製しない（ロールバックは一時スナップショットで担保する）。
        Write-Host "  Skip persistent backup for $Path (plaintext secret detected)" -ForegroundColor Yellow
        $Context[$Path] = $true
        return
    }
    $relative = Get-PortableRelativePath -Root $DestinationRoot -Path $Path
    $backupPath = Join-Path $BackupRoot $relative
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backupPath) | Out-Null
    Copy-Item -LiteralPath $Path -Destination $backupPath -Recurse -Force
    $Context[$Path] = $true
}

function New-SkillTransaction {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    $root = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-transaction-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    return [pscustomobject]@{
        Root = $root
        Entries = [System.Collections.Generic.List[object]]::new()
        EntriesByPath = @{}
        DestinationRoot = $DestinationRoot
    }
}

function Save-SkillTransactionPath {
    param([Parameter(Mandatory)]$Transaction, [Parameter(Mandatory)][string]$Path)
    $fullPath = [IO.Path]::GetFullPath($Path)
    if ($Transaction.EntriesByPath.ContainsKey($fullPath)) { return }
    $null = Get-PortableRelativePath -Root $Transaction.DestinationRoot -Path $fullPath

    $entry = [pscustomobject]@{
        Path = $fullPath
        Exists = $false
        Kind = $null
        SnapshotPath = $null
    }
    if (Test-Path -LiteralPath $fullPath -PathType Leaf -ErrorAction Stop) {
        $entry.Exists = $true
        $entry.Kind = 'File'
    }
    elseif (Test-Path -LiteralPath $fullPath -PathType Container -ErrorAction Stop) {
        $entry.Exists = $true
        $entry.Kind = 'Directory'
    }

    if ($entry.Exists) {
        $entry.SnapshotPath = Join-Path $Transaction.Root ([guid]::NewGuid().ToString('N'))
        if ($entry.Kind -eq 'Directory') {
            Copy-DirectoryContents -Source $entry.Path -Destination $entry.SnapshotPath
        }
        else {
            Copy-Item -LiteralPath $entry.Path -Destination $entry.SnapshotPath -Force | Out-Null
        }
    }

    [void]$Transaction.Entries.Add($entry)
    $Transaction.EntriesByPath[$fullPath] = $entry
}

function Restore-SkillTransaction {
    param([Parameter(Mandatory)]$Transaction)
    $errors = [System.Collections.Generic.List[object]]::new()
    for ($index = $Transaction.Entries.Count - 1; $index -ge 0; $index--) {
        $entry = $Transaction.Entries[$index]
        try {
            if (Test-Path -LiteralPath $entry.Path) {
                Remove-Item -LiteralPath $entry.Path -Force -Recurse
            }
            if ($entry.Exists) {
                if ($entry.Kind -eq 'Directory') {
                    Copy-DirectoryContents -Source $entry.SnapshotPath -Destination $entry.Path
                }
                else {
                    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $entry.Path) | Out-Null
                    Copy-Item -LiteralPath $entry.SnapshotPath -Destination $entry.Path -Force | Out-Null
                }
            }
        }
        catch {
            [void]$errors.Add([pscustomobject]@{
                Path = $entry.Path
                Message = $_.Exception.Message
            })
        }
    }
    return $errors.ToArray()
}

function Remove-SkillTransaction {
    param([Parameter(Mandatory)]$Transaction)
    try {
        if (Test-Path -LiteralPath $Transaction.Root) {
            Remove-Item -LiteralPath $Transaction.Root -Force -Recurse
        }
    }
    catch {
        Write-Warning "一時トランザクション領域を削除できませんでした: $($Transaction.Root) ($($_.Exception.Message))"
    }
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

function Remove-EmptySkillDirectories {
    param([Parameter(Mandatory)][IO.DirectoryInfo]$Directory)
    if ($Directory.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }

    foreach ($child in Get-ChildItem -LiteralPath $Directory.FullName -Directory -Force) {
        Remove-EmptySkillDirectories -Directory $child
    }

    if (-not (Get-ChildItem -LiteralPath $Directory.FullName -Force | Select-Object -First 1)) {
        # Non-recursive deletion refuses to remove files added after the emptiness check.
        $Directory.Delete()
    }
}

function Test-DotnetVersionListHasMinimumMajor {
    param(
        [AllowNull()][string[]]$Lines,
        [Parameter(Mandatory)][int]$MinimumMajor,
        [string]$Prefix = ''
    )
    $pattern = if ([string]::IsNullOrEmpty($Prefix)) {
        '^\s*(\d+)\.'
    }
    else {
        '^\s*' + [regex]::Escape($Prefix) + '\s+(\d+)\.'
    }
    foreach ($line in @($Lines)) {
        if ($null -eq $line) { continue }
        $match = [regex]::Match([string]$line, $pattern)
        if ($match.Success -and [int]$match.Groups[1].Value -ge $MinimumMajor) {
            return $true
        }
    }
    return $false
}

function Publish-AiRunnerTools {
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][hashtable]$Component)
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'dotnet SDK 10 or later is required to publish AiRunner.' }
    $sdks = @(& dotnet --list-sdks)
    if (-not (Test-DotnetVersionListHasMinimumMajor -Lines $sdks -MinimumMajor 10)) { throw 'dotnet SDK 10 or later is required to publish AiRunner.' }
    $runtimes = @(& dotnet --list-runtimes)
    if (-not (Test-DotnetVersionListHasMinimumMajor -Lines $runtimes -MinimumMajor 10 -Prefix 'Microsoft.WindowsDesktop.App')) { throw '.NET 10 or later Windows Desktop Runtime is required to run AiRunner.Progress.' }
    $staging = Join-Path ([IO.Path]::GetTempPath()) ('ai-runner-publish-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Force -Path $staging | Out-Null
        foreach ($project in @($Component.Projects)) {
            $projectPath = Join-Path $RepositoryRoot $project
            & dotnet publish $projectPath -c Release -r win-x64 --self-contained false -o $staging --nologo
            if ($LASTEXITCODE -ne 0) { throw "AiRunner publish failed with exit code $LASTEXITCODE." }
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
    param([Parameter(Mandatory)][string]$ComponentId, [Parameter(Mandatory)][string[]]$SelectedPackageIds, [Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    $checkTargets = if ([string]::IsNullOrWhiteSpace($Target)) { @('') } else { @('Codex', 'Cursor', 'Antigravity') }
    foreach ($package in @($Catalog.Packages | Where-Object { $SelectedPackageIds -notcontains $_.Id })) {
        $package = Ensure-SkillCatalogPackageLoaded -Catalog $Catalog -RepositoryRoot $RepositoryRoot -PackageId $package.Id
        foreach ($checkTarget in $checkTargets) {
            if (-not (Test-SkillPackageSupportsTarget -Package $package -Target $checkTarget)) { continue }
            if ((Get-SkillPackageComponentIds -Package $package -Target $checkTarget) -notcontains $ComponentId) { continue }
            $state = Get-SkillPackageState -Package $package -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target $checkTarget
            if ($state.State -ne 'NotInstalled') { return $true }
        }
    }

    # -Target 指定での Uninstall 時は、同一パッケージの他ターゲットに導入済みコンポーネントが残っていれば共有コンポーネントを保持する
    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        $otherTargets = @('Codex', 'Cursor', 'Antigravity') | Where-Object { $_ -ne $Target }
        foreach ($selectedId in @($SelectedPackageIds)) {
            if (-not $Catalog.PackageById.ContainsKey($selectedId)) { continue }
            $package = Ensure-SkillCatalogPackageLoaded -Catalog $Catalog -RepositoryRoot $RepositoryRoot -PackageId $selectedId
            if (-not $package.ContainsKey('TargetComponents')) { continue }
            $targetCounts = @{}
            foreach ($t in @($package.TargetComponents.Keys)) {
                foreach ($cid in @($package.TargetComponents[$t])) {
                    if (-not $targetCounts.ContainsKey($cid)) { $targetCounts[$cid] = 0 }
                    $targetCounts[$cid]++
                }
            }
            foreach ($otherTarget in $otherTargets) {
                $otherComponentIds = @(Get-SkillPackageComponentIds -Package $package -Target $otherTarget)
                if ($otherComponentIds -notcontains $ComponentId) { continue }
                $uniqueOtherIds = @($otherComponentIds | Where-Object {
                        ($_ -ne $ComponentId) -and (-not $Catalog.SharedComponentIds.Contains($_)) -and ($targetCounts[$_] -eq 1)
                    })
                foreach ($uniqueId in $uniqueOtherIds) {
                    $uniqueComponent = $Catalog.ComponentById[$uniqueId]
                    $uniqueState = Get-SkillComponentState -Component $uniqueComponent -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot
                    if ($uniqueState.State -ne 'NotInstalled') { return $true }
                }
            }
        }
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
        if ($Component.ContainsKey('IgnoreFiles')) {
            foreach ($ignore in @($Component.IgnoreFiles)) {
                $ignorePath = Join-Path $Result.Path (([string]$ignore).Replace('/', '\'))
                if (Test-Path -LiteralPath $ignorePath) {
                    Remove-Item -LiteralPath $ignorePath -Force
                }
            }
        }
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
        Remove-EmptySkillDirectories -Directory (Get-Item -LiteralPath $Result.Path -Force)
    }
}

function Install-SkillComponentContent {
    param([Parameter(Mandatory)][hashtable]$Component, [Parameter(Mandatory)]$Result, [Parameter(Mandatory)][string]$RepositoryRoot, [string]$Reviewer)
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
        if ($Component.ContainsKey('ReviewSource')) {
            [IO.File]::WriteAllText((Join-Path $Result.Path 'reviewer.txt'), $Reviewer)
        }
        return
    }

    if ($Component.Kind -eq 'PublishedDirectory') {
        Publish-AiRunnerTools -RepositoryRoot $RepositoryRoot -Destination $Result.Path -Component $Component
        return
    }
    throw "Unsupported catalog component kind: $($Component.Kind)"
}

function Test-IsRealUserProfileRoot {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    if ([string]::IsNullOrWhiteSpace($env:USERPROFILE)) { return $false }
    $destFull = [IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\')
    $homeFull = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
    return $destFull.Equals($homeFull, [StringComparison]::OrdinalIgnoreCase)
}

function Remove-DeprecatedCursorContextModeHooks {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $hooksPath = Join-Path $DestinationRoot '.cursor\hooks.json'
    if (-not (Test-Path -LiteralPath $hooksPath -PathType Leaf)) { return $false }

    $raw = [IO.File]::ReadAllText($hooksPath)
    if ($raw -notmatch 'context-mode hook cursor') { return $false }

    $doc = $raw | ConvertFrom-Json
    if ($null -eq $doc -or -not ($doc.PSObject.Properties.Name -contains 'hooks') -or $null -eq $doc.hooks) { return $false }

    $changed = $false
    $newHooks = [ordered]@{}
    foreach ($prop in $doc.hooks.PSObject.Properties) {
        $items = @($prop.Value)
        $kept = @($items | Where-Object {
            if ($null -eq $_) { return $false }
            $cmd = if ($_.PSObject.Properties.Name -contains 'command') { [string]$_.command } else { '' }
            return $cmd -notmatch 'context-mode hook cursor'
        })
        if ($kept.Count -ne $items.Count) { $changed = $true }
        if ($kept.Count -gt 0) {
            $newHooks[$prop.Name] = @($kept)
        }
    }
    if (-not $changed) { return $false }

    if (-not $PSCmdlet.ShouldProcess($hooksPath, 'Remove deprecated Cursor context-mode hooks')) {
        return $false
    }

    $doc.hooks = $newHooks
    Save-SkillTransactionPath -Transaction $Transaction -Path $hooksPath
    Backup-SkillPath -Path $hooksPath -DestinationRoot $DestinationRoot -BackupRoot $BackupRoot -Context $BackupContext -NoBackup:$NoBackup
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($hooksPath, (($doc | ConvertTo-Json -Depth 20) + [Environment]::NewLine), $utf8NoBom)
    $msg = '廃止済みの Cursor フック（context-mode hook cursor）を .cursor/hooks.json から自動削除しました'
    Write-Host "  $msg"
    if ($null -ne $Notices) { $Notices.Add($msg) }
    return $true
}

function Ensure-CodeGraphCodexPromptHook {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $hooksPath = Join-Path $DestinationRoot '.codex\hooks.json'
    $doc = if (Test-Path -LiteralPath $hooksPath -PathType Leaf) {
        ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($hooksPath))
    }
    else {
        @{ hooks = @{} }
    }

    if (-not $doc.ContainsKey('hooks') -or $null -eq $doc['hooks'] -or -not ($doc['hooks'] -is [hashtable])) {
        $doc['hooks'] = @{}
    }
    $hooksMap = $doc['hooks']
    if (-not $hooksMap.ContainsKey('UserPromptSubmit') -or $null -eq $hooksMap['UserPromptSubmit']) {
        $hooksMap['UserPromptSubmit'] = @()
    }
    $upsList = @($hooksMap['UserPromptSubmit'])

    foreach ($group in $upsList) {
        if ($null -eq $group -or -not ($group -is [hashtable]) -or -not $group.ContainsKey('hooks')) { continue }
        foreach ($entry in @($group['hooks'])) {
            if ($null -eq $entry) { continue }
            $cmd = if ($entry -is [hashtable] -and $entry.ContainsKey('command')) { [string]$entry['command'] } else { '' }
            $cmdWin = if ($entry -is [hashtable] -and $entry.ContainsKey('commandWindows')) { [string]$entry['commandWindows'] } else { '' }
            if ($cmd -match 'codegraph.*prompt-hook' -or $cmdWin -match 'codegraph.*prompt-hook') {
                return $false
            }
        }
    }

    if (-not $PSCmdlet.ShouldProcess($hooksPath, 'Add CodeGraph UserPromptSubmit hook for Codex')) {
        return $false
    }

    $hookGroup = [ordered]@{
        hooks = @(
            [ordered]@{
                type = 'command'
                command = 'codegraph prompt-hook'
                commandWindows = 'codegraph.cmd prompt-hook'
                timeout = 60
                statusMessage = 'Checking CodeGraph'
                additionalContextLimit = 10000
            }
        )
    }
    $hooksMap['UserPromptSubmit'] = @($upsList + @($hookGroup))

    Save-SkillTransactionPath -Transaction $Transaction -Path $hooksPath
    Backup-SkillPath -Path $hooksPath -DestinationRoot $DestinationRoot -BackupRoot $BackupRoot -Context $BackupContext -NoBackup:$NoBackup
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($hooksPath, ((ConvertTo-PrettyJson -InputObject $doc) + [Environment]::NewLine), $utf8NoBom)
    $msg = 'Codex 用フック（codegraph.cmd prompt-hook）を .codex/hooks.json に追加しました（ターミナルで Codex CLI（codex）を起動し /hooks を実行して承認する）'
    Write-Host "  $msg"
    if ($null -ne $Notices) { $Notices.Add($msg) }
    return $true
}

function Remove-CodeGraphCodexPromptHook {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)]$Transaction,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $hooksPath = Join-Path $DestinationRoot '.codex\hooks.json'
    if (-not (Test-Path -LiteralPath $hooksPath -PathType Leaf)) { return $false }

    $doc = ConvertFrom-JsonHashtable -Json ([IO.File]::ReadAllText($hooksPath))
    if (-not $doc.ContainsKey('hooks') -or $null -eq $doc['hooks'] -or -not ($doc['hooks'] -is [hashtable])) { return $false }
    $hooksMap = $doc['hooks']
    if (-not $hooksMap.ContainsKey('UserPromptSubmit') -or $null -eq $hooksMap['UserPromptSubmit']) { return $false }

    $upsList = @($hooksMap['UserPromptSubmit'])
    $keptGroups = @()
    $removedCount = 0

    foreach ($group in $upsList) {
        if ($null -eq $group -or -not ($group -is [hashtable]) -or -not $group.ContainsKey('hooks')) {
            $keptGroups += @($group)
            continue
        }

        $entries = @($group['hooks'])
        $keptEntries = @()
        foreach ($entry in $entries) {
            if ($null -eq $entry) { continue }
            $cmd = if ($entry -is [hashtable] -and $entry.ContainsKey('command')) { [string]$entry['command'] } else { '' }
            $cmdWin = if ($entry -is [hashtable] -and $entry.ContainsKey('commandWindows')) { [string]$entry['commandWindows'] } else { '' }
            if ($cmd -match 'codegraph.*prompt-hook' -or $cmdWin -match 'codegraph.*prompt-hook') {
                $removedCount++
                continue
            }
            $keptEntries += @($entry)
        }

        if ($keptEntries.Count -gt 0) {
            $group['hooks'] = @($keptEntries)
            $keptGroups += @($group)
        }
    }

    if ($removedCount -eq 0) { return $false }

    if (-not $PSCmdlet.ShouldProcess($hooksPath, 'Remove CodeGraph UserPromptSubmit hook for Codex')) {
        return $false
    }

    if ($keptGroups.Count -eq 0) {
        $hooksMap.Remove('UserPromptSubmit')
    }
    else {
        $hooksMap['UserPromptSubmit'] = @($keptGroups)
    }

    Save-SkillTransactionPath -Transaction $Transaction -Path $hooksPath
    Backup-SkillPath -Path $hooksPath -DestinationRoot $DestinationRoot -BackupRoot $BackupRoot -Context $BackupContext -NoBackup:$NoBackup
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($hooksPath, ((ConvertTo-PrettyJson -InputObject $doc) + [Environment]::NewLine), $utf8NoBom)
    $msg = 'Codex 用フック（codegraph.cmd prompt-hook）を .codex/hooks.json から削除しました'
    Write-Host "  $msg"
    if ($null -ne $Notices) { $Notices.Add($msg) }
    return $true
}

function Test-CodexCodeGraphInstalled {
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot,
        $Catalog = $null
    )

    $cgCatalog = $Catalog
    $needsReload = ($null -eq $cgCatalog) -or (-not $cgCatalog.PackageById.ContainsKey('mcp.codegraph'))
    if (-not $needsReload) {
        $pkgCandidate = $cgCatalog.PackageById['mcp.codegraph']
        $codexCompIds = @(Get-SkillPackageComponentIds -Package $pkgCandidate -Target 'Codex')
        if ($codexCompIds.Count -eq 0) {
            $needsReload = $true
        }
        else {
            foreach ($compId in $codexCompIds) {
                if (-not $cgCatalog.ComponentById.ContainsKey($compId)) {
                    $needsReload = $true
                    break
                }
            }
        }
    }
    if ($needsReload) {
        $cgCatalog = Get-SkillCatalogModel -RepositoryRoot $RepositoryRoot -PackageIds @('mcp.codegraph')
    }
    if (-not $cgCatalog.PackageById.ContainsKey('mcp.codegraph')) { return $false }

    $pkg = $cgCatalog.PackageById['mcp.codegraph']
    if (-not (Test-SkillPackageSupportsTarget -Package $pkg -Target 'Codex')) { return $false }
    $state = Get-SkillPackageState -Package $pkg -Catalog $cgCatalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target 'Codex'
    return ($state.State -ne 'NotInstalled')
}

function Invoke-ContextModeCodexSetup {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    if (-not (Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot)) { return $false }
    if (-not (Test-SkillCommandAvailable -CommandName 'context-mode')) { return $false }
    $nodeVer = Get-SkillCommandVersion -CommandName 'node'
    if ($null -eq $nodeVer -or $nodeVer -lt [version]'24.15.0') { return $false }

    if (-not $PSCmdlet.ShouldProcess('codex', 'Run context-mode setup --yes --agents codex')) {
        Write-Host 'WhatIf: context-mode setup --yes --agents codex'
        return $false
    }

    $setupTx = New-SkillTransaction -DestinationRoot $DestinationRoot
    $setupCommitted = $false
    $setupRolledBack = $false
    try {
        foreach ($rel in @('.codex\config.toml', '.codex\hooks.json')) {
            $targetPath = Join-Path $DestinationRoot $rel
            Save-SkillTransactionPath -Transaction $setupTx -Path $targetPath
            if (Test-Path -LiteralPath $targetPath -PathType Leaf) {
                Backup-SkillPath -Path $targetPath -DestinationRoot $DestinationRoot -BackupRoot $BackupRoot -Context $BackupContext -NoBackup:$NoBackup
            }
        }

        Write-Host 'Running context-mode setup --yes --agents codex...'
        $setupRes = Invoke-NativeCommandMergedOutput -CommandName 'context-mode' -Arguments @('setup', '--yes', '--agents', 'codex')
        if ($setupRes.ExitCode -ne 0) {
            $rollbackErrors = @(Restore-SkillTransaction -Transaction $setupTx)
            if ($rollbackErrors.Count -eq 0) {
                $setupRolledBack = $true
                $msg = "context-mode setup --yes --agents codex が終了コード $($setupRes.ExitCode) を返しました。.codex/config.toml と .codex/hooks.json を実行前の状態へ復元しました。context-mode doctor --agents codex で状態を確認する"
            }
            else {
                $rollbackDetails = ($rollbackErrors | ForEach-Object { "$($_.Path): $($_.Message)" }) -join '; '
                $msg = "context-mode setup --yes --agents codex が終了コード $($setupRes.ExitCode) を返しました。復元にも失敗したためスナップショットを確認してください: $($setupTx.Root) ($rollbackDetails)"
            }
            Write-Host $msg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($msg) }
            return $false
        }
        $setupCommitted = $true
        return $true
    }
    catch {
        $originalMessage = $_.Exception.Message
        $rollbackErrors = @(Restore-SkillTransaction -Transaction $setupTx)
        if ($rollbackErrors.Count -eq 0) {
            $setupRolledBack = $true
            $msg = "context-mode setup --yes --agents codex で例外が発生しました: $originalMessage（.codex/config.toml と .codex/hooks.json を実行前の状態へ復元しました）"
        }
        else {
            $rollbackDetails = ($rollbackErrors | ForEach-Object { "$($_.Path): $($_.Message)" }) -join '; '
            $msg = "context-mode setup --yes --agents codex で例外が発生しました: $originalMessage（復元にも失敗したためスナップショットを確認してください: $($setupTx.Root) ($rollbackDetails)）"
        }
        Write-Host $msg -ForegroundColor Yellow
        if ($null -ne $Notices) { $Notices.Add($msg) }
        return $false
    }
    finally {
        if ($setupCommitted -or $setupRolledBack) {
            Remove-SkillTransaction -Transaction $setupTx
        }
        else {
            Write-Warning "context-mode setup のロールバックに失敗したため、一時スナップショットを保持しています: $($setupTx.Root)"
        }
    }
}

function Invoke-EnsureCodeGraphCodexHookSafely {
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][hashtable]$BackupContext,
        [switch]$NoBackup,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $postTx = New-SkillTransaction -DestinationRoot $DestinationRoot
    $committed = $false
    $rolledBack = $false
    try {
        [void](Ensure-CodeGraphCodexPromptHook -DestinationRoot $DestinationRoot -Transaction $postTx -BackupRoot $BackupRoot -BackupContext $BackupContext -NoBackup:$NoBackup -Notices $Notices)
        $committed = $true
    }
    catch {
        $originalMessage = $_.Exception.Message
        $rollbackErrors = @(Restore-SkillTransaction -Transaction $postTx)
        if ($rollbackErrors.Count -eq 0) {
            $rolledBack = $true
            throw
        }

        $rollbackDetails = ($rollbackErrors | ForEach-Object { "$($_.Path): $($_.Message)" }) -join '; '
        throw "CodeGraph フックの再保証に失敗しました: $originalMessage ロールバックにも失敗しました。スナップショットを確認してください: $($postTx.Root) ($rollbackDetails)"
    }
    finally {
        if ($committed -or $rolledBack) {
            Remove-SkillTransaction -Transaction $postTx
        }
        else {
            Write-Warning "CodeGraph フック再保証のロールバックに失敗したため、一時スナップショットを保持しています: $($postTx.Root)"
        }
    }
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
        [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target,
        [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Reviewer,
        [switch]$Force,
        [switch]$PromptForForce,
        [switch]$NoBackup,
        [switch]$SkipBootstrap,
        [switch]$NonInteractive,
        [switch]$SuppressNextSteps,
        [switch]$CloseRunningApps,
        [switch]$SkipCloseApps,
        [AllowEmptyCollection()][string[]]$RestartedTargets = @(),
        [hashtable]$PreparedReviewers = @{},
        [hashtable]$OperationResult = $null
    )
    if ($null -ne $OperationResult) {
        $OperationResult['Canceled'] = $false
    }
    $destinationRoot = [IO.Path]::GetFullPath($DestinationRoot)
    $catalog = Get-SkillCatalogModel -RepositoryRoot $RepositoryRoot -PackageIds $PackageIds
    $operationPackageIds = @(Resolve-SkillPackageOperationPlan -Action $Action -PackageIds $PackageIds -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot)
    if (-not [string]::IsNullOrWhiteSpace($Target)) {
        $unsupported = @($operationPackageIds | Where-Object { -not (Test-SkillPackageSupportsTarget -Package $catalog.PackageById[$_] -Target $Target) })
        if ($unsupported.Count -gt 0) { throw "The selected target '$Target' does not support: $($unsupported -join ', ')" }
    }

    if ($operationPackageIds -contains 'ai.peer-review') {
        if (-not $Target) { throw '外部AIレビューには -Target が必要です。' }
        if ($Action -ne 'Uninstall') {
            $reviewComponent = Get-SkillPackageComponentIds -Package $catalog.PackageById['ai.peer-review'] -Target $Target |
                ForEach-Object { $catalog.ComponentById[$_] } | Where-Object { $_.ContainsKey('ReviewSource') }
            $savedReviewer = Get-AiPeerReviewSetting -Source $Target -SkillDirectory (Join-Path $destinationRoot $reviewComponent.Destination)
            if (-not $Reviewer) { $Reviewer = $savedReviewer }
            if ($Reviewer -and (Get-AiPeerReviewChoices -Source $Target) -notcontains $Reviewer) {
                throw '依頼元と異なる AI を -Reviewer に指定してください。'
            }
            if (-not $Reviewer -and -not $WhatIfPreference) {
                throw '外部AIレビューの依頼先を -Reviewer で指定してください。'
            }
            if ($Action -eq 'Install' -and $savedReviewer -and $savedReviewer -ne $Reviewer) {
                throw '外部AIレビューの依頼先を変更するには ReInstall を選んでください。'
            }
        }
        elseif ($Reviewer) { throw '-Reviewer is only supported during Install or Reinstall.' }
    }
    elseif ($Reviewer) { throw '-Reviewer requires the ai.peer-review package.' }

    $notices = [Collections.Generic.List[string]]::new()
    $actionTargets = if ([string]::IsNullOrWhiteSpace($Target)) {
        @(foreach ($candidateTarget in @('Antigravity', 'Codex', 'Cursor')) {
            $supportsAny = $false
            foreach ($pkgId in @($operationPackageIds)) {
                if ($catalog.PackageById.ContainsKey($pkgId) -and (Test-SkillPackageSupportsTarget -Package $catalog.PackageById[$pkgId] -Target $candidateTarget)) {
                    $supportsAny = $true
                    break
                }
            }
            if ($supportsAny) { $candidateTarget }
        })
    }
    else {
        @($Target)
    }

    $shutdownResult = New-AiAppShutdownResult -Action 'Continue'
    if (-not $SkipCloseApps) {
        $shutdownResult = Invoke-AiAppShutdownPrompt -Targets $actionTargets -DestinationRoot $destinationRoot -NonInteractive:$NonInteractive -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps -WhatIf:$WhatIfPreference -Notices $notices
        if ($shutdownResult.Action -eq 'Canceled') {
            if ($null -ne $OperationResult) {
                $OperationResult['Canceled'] = $true
            }
            return
        }
    }

    $allRestartedTargets = [Collections.Generic.List[string]]::new()
    foreach ($rt in @($RestartedTargets)) {
        if (-not [string]::IsNullOrWhiteSpace($rt) -and -not $allRestartedTargets.Contains($rt)) {
            $allRestartedTargets.Add($rt)
        }
    }

    try {
        if ($Action -eq 'Install' -or $Action -eq 'Reinstall') {
            Ensure-SkillPrerequisites -PackageIds $operationPackageIds -Catalog $catalog -Action $Action -SkipBootstrap:$SkipBootstrap -NonInteractive:$NonInteractive -Notices $notices
        }

        $packageStates = @()
        foreach ($id in $operationPackageIds) {
            $package = $catalog.PackageById[$id]
            $packageStates += Get-SkillPackageState -Package $package -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot -Target $Target
        }

        $backupRoot = Join-Path $destinationRoot ('.codex\backups\ai_skills\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $backupContext = @{}
        $processedComponentIds = @{}
        $browserReaderSharedIds = @('component.browser-reader.server', 'component.browser-reader.extension')
        $browserReaderInstalled = $false
        $browserReaderRemoved = $false
        $browserReaderStopped = $false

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
                if ($null -ne $OperationResult) {
                    $OperationResult['Canceled'] = $true
                }
                return
            }

            $Force = $true
        }

        $reviewCli = $null
        if ($Reviewer -and -not $SkipBootstrap -and -not $PreparedReviewers.ContainsKey($Reviewer) -and
            $PSCmdlet.ShouldProcess("$Reviewer CLI", 'Prepare external AI review')) {
            $reviewCli = Initialize-AiPeerReviewCli -Reviewer $Reviewer
        }

        # The official CodeGraph installer and prerequisite bootstrap can change external user state.
        # This transaction only covers managed paths under the selected destination root.
        $transaction = New-SkillTransaction -DestinationRoot $destinationRoot
        $transactionCommitted = $false
        $transactionRolledBack = $false
        try {
            foreach ($packageState in $packageStates) {
                Write-Host ("{0}: {1} [{2}]" -f $packageState.Package.DisplayName, $packageState.State, $Action)
                $preferInstallerOk = $false
                if (($Action -eq 'Install' -or $Action -eq 'Reinstall') -and [string]::IsNullOrWhiteSpace($Target) -and (Test-PackageHasPreferInstaller -Package $packageState.Package -InstallerName 'CodeGraph')) {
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

                    if (($Action -eq 'Install' -or $Action -eq 'Reinstall') -and ($component.Id -eq 'component.browser-reader.extension') -and ($state -eq 'MissingRuntime')) {
                        # 配布ファイル本体は完全一致のため再コピーを省き、トランザクション内で実行時設定のみ再生成する
                        Write-Host "  repair runtime config for $($component.DisplayName)"
                        $browserReaderInstalled = $true
                        $processedComponentIds[$component.Id] = $true
                        continue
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
                        $shared = Test-ComponentIsShared -ComponentId $component.Id -SelectedPackageIds $operationPackageIds -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot -Target $Target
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

                    Save-SkillTransactionPath -Transaction $transaction -Path $result.Path
                    Backup-SkillPath -Path $result.Path -DestinationRoot $destinationRoot -BackupRoot $backupRoot -Context $backupContext -NoBackup:$NoBackup
                    if ($Action -eq 'Uninstall') {
                        if ((-not $browserReaderStopped) -and ($browserReaderSharedIds -contains $component.Id)) {
                            Stop-BrowserReaderBridge -DestinationRoot $destinationRoot
                            $browserReaderStopped = $true
                        }
                        Remove-SkillComponentContent -Component $component -Result $result
                        if ($browserReaderSharedIds -contains $component.Id) {
                            $browserReaderRemoved = $true
                        }
                    }
                    else {
                        Install-SkillComponentContent -Component $component -Result $result -RepositoryRoot $RepositoryRoot -Reviewer $Reviewer
                        if ($browserReaderSharedIds -contains $component.Id) {
                            $browserReaderInstalled = $true
                        }
                    }
                    $processedComponentIds[$component.Id] = $true
                }
            }

            # 実行時設定の作成・削除をトランザクション内に含め、書き込み失敗時は全コンポーネントをロールバックさせる
            $brRoot = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
            $brRuntimeDir = Join-Path $brRoot 'runtime'
            $brExtConfigPath = Join-Path $brRoot 'extension\config.local.json'
            if ($browserReaderInstalled) {
                if ($PSCmdlet.ShouldProcess($brRuntimeDir, 'Update Browser Reader runtime config')) {
                    Save-SkillTransactionPath -Transaction $transaction -Path $brRuntimeDir
                    Save-SkillTransactionPath -Transaction $transaction -Path $brExtConfigPath
                    Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot
                }
            }
            elseif ($browserReaderRemoved) {
                if ($PSCmdlet.ShouldProcess($brRuntimeDir, 'Remove Browser Reader runtime config')) {
                    Save-SkillTransactionPath -Transaction $transaction -Path $brRuntimeDir
                    Save-SkillTransactionPath -Transaction $transaction -Path $brExtConfigPath
                    Remove-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot
                }
            }

            $cursorTargetIncluded = [string]::IsNullOrWhiteSpace($Target) -or ($Target -eq 'Cursor')
            $codexTargetIncluded = [string]::IsNullOrWhiteSpace($Target) -or ($Target -eq 'Codex')

            if ($cursorTargetIncluded -and ($operationPackageIds -contains 'mcp.context-mode')) {
                # Install / Reinstall / Uninstall のいずれでも廃止済み Cursor フックが残らないよう除去する。
                [void](Remove-DeprecatedCursorContextModeHooks -DestinationRoot $destinationRoot -Transaction $transaction -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices)
            }
            if ($Action -eq 'Install' -or $Action -eq 'Reinstall') {
                $secretTargets = if ([string]::IsNullOrWhiteSpace($Target)) { @('Cursor', 'Codex', 'Antigravity') } else { @($Target) }
                [void](Protect-McpPlaintextSecrets -DestinationRoot $destinationRoot -Transaction $transaction -BackupRoot $backupRoot -BackupContext $backupContext -Targets $secretTargets -NoBackup:$NoBackup -Notices $notices)
                if ($codexTargetIncluded -and ($operationPackageIds -contains 'mcp.codegraph')) {
                    [void](Ensure-CodeGraphCodexPromptHook -DestinationRoot $destinationRoot -Transaction $transaction -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices)
                }
            }
            elseif ($Action -eq 'Uninstall') {
                if ($codexTargetIncluded -and ($operationPackageIds -contains 'mcp.codegraph')) {
                    [void](Remove-CodeGraphCodexPromptHook -DestinationRoot $destinationRoot -Transaction $transaction -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices)
                }
            }

            $transactionCommitted = $true
        }
        catch {
            $originalMessage = $_.Exception.Message
            $rollbackErrors = @(Restore-SkillTransaction -Transaction $transaction)
            if ($rollbackErrors.Count -eq 0) {
                $transactionRolledBack = $true
                throw
            }

            $rollbackDetails = ($rollbackErrors | ForEach-Object { "$($_.Path): $($_.Message)" }) -join '; '
            throw "配布処理に失敗しました: $originalMessage ロールバックにも失敗しました。スナップショットを確認してください: $($transaction.Root) ($rollbackDetails)"
        }
        finally {
            if ($transactionCommitted -or $transactionRolledBack) {
                Remove-SkillTransaction -Transaction $transaction
            }
            else {
                Write-Warning "配布処理のロールバックに失敗したため、一時スナップショットを保持しています: $($transaction.Root)"
            }
        }

        if ($browserReaderInstalled) {
            Write-BrowserReaderPostInstallNotice -DestinationRoot $destinationRoot
        }
        elseif ($browserReaderRemoved) {
            Write-BrowserReaderPostUninstallNotice -DestinationRoot $destinationRoot
        }

        if (($backupContext.Count -gt 0) -and (-not $NoBackup)) {
            Write-Host "Backup created: $backupRoot"
        }

        if (($Action -eq 'Install' -or $Action -eq 'Reinstall') -and (-not $SkipBootstrap) -and (-not $WhatIfPreference) -and ($operationPackageIds -contains 'mcp.context-mode') -and ([string]::IsNullOrWhiteSpace($Target) -or ($Target -eq 'Codex'))) {
            # setup の成否にかかわらず、mcp.codegraph 導入済みなら codegraph の UserPromptSubmit フックが残っていることを再保証する
            [void](Invoke-ContextModeCodexSetup -DestinationRoot $destinationRoot -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices)
            if (($operationPackageIds -contains 'mcp.codegraph') -or (Test-CodexCodeGraphInstalled -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot -Catalog $catalog)) {
                Invoke-EnsureCodeGraphCodexHookSafely -DestinationRoot $destinationRoot -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices
            }
        }

        if ($reviewCli) {
            Request-AiPeerReviewAuthentication -Reviewer $Reviewer -Executable $reviewCli -NonInteractive:$NonInteractive
            $PreparedReviewers[$Reviewer] = $true
        }
    }
    finally {
        if (-not $WhatIfPreference -and @($shutdownResult.ClosedDesktopApps).Count -gt 0) {
            $didRestart = @(Restart-ClosedAiApps -ClosedDesktopApps $shutdownResult.ClosedDesktopApps -IncompleteTargets $shutdownResult.IncompleteTargets -Notices $notices)
            foreach ($rt in $didRestart) {
                if (-not [string]::IsNullOrWhiteSpace($rt) -and -not $allRestartedTargets.Contains($rt)) {
                    $allRestartedTargets.Add($rt)
                }
            }
        }
    }

    if ($null -ne $OperationResult) {
        $OperationResult['Notices'] = $notices.ToArray()
        $OperationResult['OperationPackageIds'] = $operationPackageIds
    }

    if (-not $SuppressNextSteps -and ($Action -eq 'Install' -or $Action -eq 'Reinstall') -and (-not $WhatIfPreference)) {
        $filteredExtra = @($notices | Where-Object { $_ -notmatch '^Skipped prerequisite update \(-SkipBootstrap\):' })
        $isLiveProfile = Test-IsRealUserProfileRoot -DestinationRoot $destinationRoot
        $checklistItems = @(Get-EnvironmentPendingNotices -DestinationRoot $destinationRoot -Targets $actionTargets -PackageIds $operationPackageIds -ExtraNotices $filteredExtra -RestartedTargets $allRestartedTargets.ToArray() -SkipEnvironmentProbe:(-not $isLiveProfile))
        if ($checklistItems.Count -gt 0 -and ($isLiveProfile -or $filteredExtra.Count -gt 0)) {
            Write-SkillNextStepsChecklist -Items $checklistItems
        }
    }
    elseif (-not $SuppressNextSteps -and $notices.Count -gt 0) {
        $filteredExtra = @($notices | Where-Object { $_ -notmatch '^Skipped prerequisite update \(-SkipBootstrap\):' })
        if ($filteredExtra.Count -gt 0) {
            Write-SkillNextStepsChecklist -Items $filteredExtra
        }
    }
}

function Get-SkillPackageRows {
    param(
        [Parameter(Mandatory)]$Catalog,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot,
        $Marks = $null,
        [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target
    )
    $packages = @($Catalog.Packages | Where-Object { Test-SkillPackageSupportsTarget -Package $_ -Target $Target })
    $statesById = @{}
    $reviewer = $null
    foreach ($package in $packages) {
        $state = Get-SkillPackageState -Package $package -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target $Target
        $statesById[[string]$package.Id] = $state.State
        if ($package.Id -eq 'ai.peer-review') {
            $reviewer = $state.Components | Where-Object { $_.Component.ContainsKey('ReviewSource') } |
                ForEach-Object { if ($_.Result.PSObject.Properties['Reviewer']) { $_.Result.Reviewer } } | Select-Object -First 1
        }
    }

    foreach ($package in $packages) {
        $packageId = [string]$package.Id
        $parentId = Get-SkillPackageParentId -Package $package
        $displayState = $statesById[$packageId]
        if (-not [string]::IsNullOrWhiteSpace($parentId) -and $statesById[$parentId] -eq 'NotInstalled' -and $displayState -eq 'NotInstalled') {
            $displayState = 'Requires parent'
        }
        $mark = if ($null -ne $Marks -and $Marks.ContainsKey($packageId)) {
            [string]$Marks[$packageId]
        }
        else {
            Get-SkillPackageBaselineMark -State $statesById[$packageId]
        }
        $rowReviewer = if ($packageId -eq 'ai.peer-review') { $reviewer }
        [pscustomobject]@{
            Package = $package
            State = $statesById[$packageId]
            DisplayState = $displayState
            Mark = $mark
            ParentPackageId = $parentId
            Reviewer = $rowReviewer
            Depth = if ([string]::IsNullOrWhiteSpace($parentId)) { 0 } else { 1 }
        }
    }
}

function New-SkillPackageSelectionState {
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target)
    $rows = @(Get-SkillPackageRows -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target $Target)
    $marks = New-SkillPackageMarkMap -Rows $rows
    return [pscustomobject]@{
        Marks = $marks
        Baseline = Copy-SkillPackageMarkMap -Marks $marks
        Rows = @(Get-SkillPackageRows -Catalog $Catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Marks $marks -Target $Target)
    }
}

function Get-SkillSelectionTargetChanges {
    param(
        [Parameter(Mandatory)][string[]]$Targets,
        [Parameter(Mandatory)][hashtable]$SelectionStates
    )

    $items = [Collections.Generic.List[object]]::new()
    foreach ($targetName in @($Targets)) {
        if (-not $SelectionStates.ContainsKey($targetName)) { continue }
        $targetState = $SelectionStates[$targetName]
        $targetChanges = Get-SkillPackageDesiredChanges -Rows $targetState.Rows -Marks $targetState.Marks -Baseline $targetState.Baseline
        if ($targetChanges.HasChanges) {
            $items.Add([pscustomobject]@{
                Target = $targetName
                Changes = $targetChanges
            })
        }
    }

    $summary = if ($items.Count -eq 0) {
        'Changes: (none)'
    }
    else {
        'Changes: ' + (($items | ForEach-Object { "[$($_.Target)] " + ($_.Changes.Summary -replace '^Changes:\s*', '') }) -join ' | ')
    }

    return [pscustomobject]@{
        Items = $items.ToArray()
        HasChanges = ($items.Count -gt 0)
        Summary = $summary
    }
}

function Invoke-SkillSelectionChanges {
    param(
        [Parameter(Mandatory)]$TargetChanges,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$DestinationRoot,
        [hashtable]$Reviewers = @{},
        [switch]$Force,
        [switch]$PromptForForce,
        [switch]$NoBackup,
        [switch]$SkipBootstrap,
        [switch]$CloseRunningApps,
        [switch]$SkipCloseApps,
        [switch]$WhatIf,
        [hashtable]$SelectionResult = $null
    )

    if ($null -ne $SelectionResult) {
        $SelectionResult['ShutdownCanceled'] = $false
    }
    $effectiveWhatIf = [bool]$WhatIf -or [bool]$WhatIfPreference
    # 移行時（例: Codex 削除 + Cursor 導入）に共有コンポーネントとトークンを途中消失させないため、全ターゲット横断でフェーズ順に実行する
    $allTargets = @($TargetChanges.Items | ForEach-Object { [string]$_.Target } | Select-Object -Unique)

    $sharedNotices = [Collections.Generic.List[string]]::new()
    $shutdownResult = Invoke-AiAppShutdownPrompt -Targets $allTargets -DestinationRoot $DestinationRoot -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps -WhatIf:$effectiveWhatIf -Notices $sharedNotices
    if ($shutdownResult.Action -eq 'Canceled') {
        if ($null -ne $SelectionResult) {
            $SelectionResult['ShutdownCanceled'] = $true
        }
        return
    }

    $preparedReviewers = @{}
    $syncedTargets = [Collections.Generic.List[string]]::new()
    $syncedPackageIds = [Collections.Generic.List[string]]::new()
    $restartedTargets = @()
    try {
        foreach ($item in @($TargetChanges.Items)) {
            if ($item.Changes.InstallIds.Count -gt 0) {
                $opResult = @{}
                $reviewer = if ($item.Changes.InstallIds -contains 'ai.peer-review') { [string]$Reviewers[$item.Target] } else { '' }
                Invoke-SkillManagerOperation -Action Install -PackageIds $item.Changes.InstallIds -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target ([string]$item.Target) -Reviewer $reviewer -PreparedReviewers $preparedReviewers -Force:$Force -PromptForForce:$PromptForForce -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -SkipCloseApps -SuppressNextSteps -WhatIf:$effectiveWhatIf -OperationResult $opResult
                if ($opResult.ContainsKey('Notices')) {
                    foreach ($n in @($opResult['Notices'])) { $sharedNotices.Add([string]$n) }
                }
                if ($opResult.ContainsKey('Canceled') -and [bool]$opResult['Canceled']) {
                    Write-Host 'Canceled remaining selection changes.' -ForegroundColor Yellow
                    return
                }
                $tName = [string]$item.Target
                if (-not $syncedTargets.Contains($tName)) { $syncedTargets.Add($tName) }
                $ids = if ($opResult.ContainsKey('OperationPackageIds')) { @($opResult['OperationPackageIds']) } else { @($item.Changes.InstallIds) }
                foreach ($pidItem in $ids) {
                    if (-not $syncedPackageIds.Contains([string]$pidItem)) { $syncedPackageIds.Add([string]$pidItem) }
                }
            }
        }
        foreach ($item in @($TargetChanges.Items)) {
            if ($item.Changes.ReinstallIds.Count -gt 0) {
                $opResult = @{}
                $reviewer = if ($item.Changes.ReinstallIds -contains 'ai.peer-review') { [string]$Reviewers[$item.Target] } else { '' }
                Invoke-SkillManagerOperation -Action Reinstall -PackageIds $item.Changes.ReinstallIds -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target ([string]$item.Target) -Reviewer $reviewer -PreparedReviewers $preparedReviewers -Force:$Force -PromptForForce:$PromptForForce -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -SkipCloseApps -SuppressNextSteps -WhatIf:$effectiveWhatIf -OperationResult $opResult
                if ($opResult.ContainsKey('Notices')) {
                    foreach ($n in @($opResult['Notices'])) { $sharedNotices.Add([string]$n) }
                }
                if ($opResult.ContainsKey('Canceled') -and [bool]$opResult['Canceled']) {
                    Write-Host 'Canceled remaining selection changes.' -ForegroundColor Yellow
                    return
                }
                $tName = [string]$item.Target
                if (-not $syncedTargets.Contains($tName)) { $syncedTargets.Add($tName) }
                $ids = if ($opResult.ContainsKey('OperationPackageIds')) { @($opResult['OperationPackageIds']) } else { @($item.Changes.ReinstallIds) }
                foreach ($pidItem in $ids) {
                    if (-not $syncedPackageIds.Contains([string]$pidItem)) { $syncedPackageIds.Add([string]$pidItem) }
                }
            }
        }
        foreach ($item in @($TargetChanges.Items)) {
            if ($item.Changes.UninstallIds.Count -gt 0) {
                $opResult = @{}
                Invoke-SkillManagerOperation -Action Uninstall -PackageIds $item.Changes.UninstallIds -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target ([string]$item.Target) -Force:$Force -PromptForForce:$PromptForForce -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -SkipCloseApps -SuppressNextSteps -WhatIf:$effectiveWhatIf -OperationResult $opResult
                if ($opResult.ContainsKey('Notices')) {
                    foreach ($n in @($opResult['Notices'])) { $sharedNotices.Add([string]$n) }
                }
            }
        }
    }
    finally {
        if (-not $effectiveWhatIf -and @($shutdownResult.ClosedDesktopApps).Count -gt 0) {
            $restartedTargets = @(Restart-ClosedAiApps -ClosedDesktopApps $shutdownResult.ClosedDesktopApps -IncompleteTargets $shutdownResult.IncompleteTargets -Notices $sharedNotices)
        }

        if (-not $effectiveWhatIf) {
            $filteredExtra = @($sharedNotices | Where-Object { $_ -notmatch '^Skipped prerequisite update \(-SkipBootstrap\):' })
            $isLiveProfile = Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot
            if ($syncedTargets.Count -gt 0) {
                $checklistItems = @(Get-EnvironmentPendingNotices -DestinationRoot $DestinationRoot -Targets $syncedTargets.ToArray() -PackageIds $syncedPackageIds.ToArray() -ExtraNotices $filteredExtra -RestartedTargets $restartedTargets -SkipEnvironmentProbe:(-not $isLiveProfile))
                if ($checklistItems.Count -gt 0 -and ($isLiveProfile -or $filteredExtra.Count -gt 0)) {
                    Write-SkillNextStepsChecklist -Items $checklistItems
                }
            }
            elseif ($filteredExtra.Count -gt 0) {
                Write-SkillNextStepsChecklist -Items $filteredExtra
            }
        }
    }
}

function Step-SkillCursorIndex {
    param(
        [Parameter(Mandatory)][int]$Cursor,
        [Parameter(Mandatory)][int]$Delta,
        [Parameter(Mandatory)][int]$Count
    )
    if ($Count -le 0) { return 0 }
    return (($Cursor + $Delta) % $Count + $Count) % $Count
}

function Read-AiPeerReviewer {
    param([Parameter(Mandatory)][string]$Source, [AllowNull()][string]$Default)

    $choices = @(Get-AiPeerReviewChoices -Source $Source)
    $defaultHint = if ($Default) { " / Enter: $Default" } else { '' }
    while ($true) {
        $reply = ([string](Read-Host "[$Source] 外部AIレビューの依頼先 [1: $($choices[0]) / 2: $($choices[1])$defaultHint / Q: 中止]")).Trim()
        switch ($reply) {
            '1' { return $choices[0] }
            '2' { return $choices[1] }
            'q' { return }
            '' { if ($Default) { return $Default } }
        }
    }
}

function Invoke-SkillManagerInteractive {
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$DestinationRoot, [AllowEmptyString()][ValidateSet('', 'Codex', 'Cursor', 'Antigravity')][string]$Target, [switch]$Force, [switch]$NoBackup, [switch]$SkipBootstrap, [switch]$CloseRunningApps, [switch]$SkipCloseApps)
    $catalog = Get-SkillCatalogModel -RepositoryRoot $RepositoryRoot -LoadAllComponents
    $targets = @('Codex', 'Cursor', 'Antigravity')
    $targetIndex = if ([string]::IsNullOrWhiteSpace($Target)) { 0 } else { [Array]::IndexOf($targets, $Target) }
    $activeTarget = $targets[$targetIndex]
    $selectionStates = @{}

    function Set-ActiveTargetState {
        param([string]$NewTarget)
        if (-not $selectionStates.ContainsKey($NewTarget)) {
            $selectionStates[$NewTarget] = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target $NewTarget
        }
        $state = $selectionStates[$NewTarget]
        $state.Rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Marks $state.Marks -Target $NewTarget)
        return $state
    }

    $state = Set-ActiveTargetState -NewTarget $activeTarget
    $cursor = 0
    $selectionMessage = $null
    $startupReminder = Get-BrowserReaderStartupReminder -DestinationRoot $DestinationRoot
    if ($startupReminder.NeedsExtensionLoad) {
        Write-BrowserReaderExtensionInstallGuide -ExtensionDir $startupReminder.ExtensionDir -CopyToClipboard
        [void](Read-Host '確認したら Enter キーで Skill Manager を開きます')
        $selectionMessage = $startupReminder.ShortMessage
    }
    elseif (Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot) {
        $envReminder = Get-SkillStartupEnvironmentReminders -DestinationRoot $DestinationRoot
        if (-not [string]::IsNullOrWhiteSpace($envReminder)) {
            $selectionMessage = $envReminder
        }
    }
    $renderer = New-SkillConsoleRenderer
    try {
        while ($true) {
            $rows = $state.Rows
            $marks = $state.Marks
            $baseline = $state.Baseline
            $allChanges = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates
            if (-not $renderer.Started) {
                Start-SkillConsoleRenderer -Renderer $renderer -Rows $rows -Cursor $cursor -Marks $marks -Target $activeTarget -ChangesText $allChanges.Summary -SelectionMessage $selectionMessage -ClearScreen
            }

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                'UpArrow' { $cursor = Step-SkillCursorIndex -Cursor $cursor -Delta -1 -Count $rows.Count }
                'DownArrow' { $cursor = Step-SkillCursorIndex -Cursor $cursor -Delta 1 -Count $rows.Count }
                'LeftArrow' { $targetIndex = ($targetIndex - 1 + $targets.Count) % $targets.Count }
                'RightArrow' { $targetIndex = ($targetIndex + 1) % $targets.Count }
                'Spacebar' {
                    $packageId = [string]$rows[$cursor].Package.Id
                    $selectionChange = Set-SkillPackageSelection -Rows $rows -Cursor $cursor -Marks $marks -Baseline $baseline -Select:([string]$marks[$packageId] -eq 'Absent')
                    $selectionMessage = $selectionChange.Message
                }
                'R' {
                    $selectionMessage = (Set-SkillPackageReinstallMark -Rows $rows -Cursor $cursor -Marks $marks).Message
                }
                'I' {
                    $helpPackage = $rows[$cursor].Package
                    Invoke-SkillHelpDialog -Renderer $renderer -Title ([string]$helpPackage.DisplayName) -Text (Get-SkillPackageHelpText -RepositoryRoot $RepositoryRoot -PackageId ([string]$helpPackage.Id)
                    )
                    $renderer = New-SkillConsoleRenderer
                    continue
                }
                'Enter' {
                    if (-not $allChanges.HasChanges) { $selectionMessage = 'No changes to apply.'; break }
                    Stop-SkillConsoleRenderer -Renderer $renderer -Clear
                    foreach ($item in @($allChanges.Items)) {
                        $itemTarget = [string]$item.Target
                        $itemChanges = $item.Changes
                        $itemOperationIds = @($itemChanges.UninstallIds + $itemChanges.InstallIds + $itemChanges.ReinstallIds | Select-Object -Unique)
                        Write-Host ("[{0}] {1}" -f $itemTarget, $itemChanges.Summary) -ForegroundColor Cyan
                        Write-Host ('  Packages: ' + ($itemOperationIds -join ', '))
                        Write-Host ('  Dependencies: ' + ((Get-SelectedComponentIds -PackageIds $itemOperationIds -Catalog $catalog -Target $itemTarget | ForEach-Object { $catalog.ComponentById[$_].DisplayName }) -join ', '))
                    }
                    $reviewers = @{}
                    $reviewSelectionCanceled = $false
                    foreach ($item in @($allChanges.Items)) {
                        if (($item.Changes.InstallIds + $item.Changes.ReinstallIds) -notcontains 'ai.peer-review') { continue }
                        $reviewRow = $selectionStates[[string]$item.Target].Rows | Where-Object { $_.Package.Id -eq 'ai.peer-review' }
                        $reviewer = Read-AiPeerReviewer -Source $item.Target -Default $reviewRow.Reviewer
                        if (-not $reviewer) {
                            $reviewSelectionCanceled = $true
                            break
                        }
                        $reviewers[$item.Target] = $reviewer
                        Write-Host "  [$($item.Target)] 外部AIレビューの依頼先: $reviewer"
                    }
                    $targetList = (@($allChanges.Items | ForEach-Object { [string]$_.Target }) -join ', ')
                    $confirmation = if (-not $reviewSelectionCanceled) { Read-Host "Execute for ${targetList}? [y/N]" }
                    if ($confirmation -match '^(y|yes)$') {
                        $selectionResult = @{}
                        Invoke-SkillSelectionChanges -TargetChanges $allChanges -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Reviewers $reviewers -Force:$Force -PromptForForce -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps -WhatIf:$WhatIfPreference -SelectionResult $selectionResult
                        if (-not [bool]$selectionResult['ShutdownCanceled']) {
                            foreach ($loadedTarget in @($selectionStates.Keys)) {
                                $selectionStates[$loadedTarget] = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Target $loadedTarget
                            }
                            $state = $selectionStates[$activeTarget]
                            $selectionMessage = $null
                        }
                    }
                    else { Write-Host 'Canceled.' }
                    [void](Read-Host 'Press Enter to continue')
                    $renderer = New-SkillConsoleRenderer
                    continue
                }
                'Q' { return }
            }

            if ($key.Key -eq 'LeftArrow' -or $key.Key -eq 'RightArrow') {
                $activeTarget = $targets[$targetIndex]
                $state = Set-ActiveTargetState -NewTarget $activeTarget
                $cursor = 0
                $selectionMessage = "Selected AI: $activeTarget"
                $renderer = New-SkillConsoleRenderer
                continue
            }

            $state.Rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $RepositoryRoot -DestinationRoot $DestinationRoot -Marks $marks -Target $activeTarget)
            $allChanges = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates
            Update-SkillConsoleRenderer -Renderer $renderer -Rows $state.Rows -Cursor $cursor -Marks $marks -Target $activeTarget -ChangesText $allChanges.Summary -SelectionMessage $selectionMessage
        }
    }
    finally { Stop-SkillConsoleRenderer -Renderer $renderer }
}
