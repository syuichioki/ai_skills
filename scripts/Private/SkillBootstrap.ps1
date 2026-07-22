Set-StrictMode -Version Latest

function Update-SessionPathFromRegistry {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if (-not [string]::IsNullOrWhiteSpace($machine)) { $parts += $machine }
    if (-not [string]::IsNullOrWhiteSpace($user)) { $parts += $user }
    if ($parts.Count -gt 0) {
        $env:Path = ($parts -join ';')
    }
}

function Test-SkillCommandAvailable {
    param([Parameter(Mandatory)][string]$CommandName)
    return [bool](Get-Command $CommandName -ErrorAction SilentlyContinue)
}

function Get-WingetAppInstallerHelp {
    return @(
        'winget (App Installer) is required to install Node.js or Git automatically.'
        'Install App Installer from the Microsoft Store: ms-windows-store://pdp/?productid=9NBLGGH4NNS1'
        'Or: https://apps.microsoft.com/detail/9nblggh4nns1'
    ) -join ' '
}

function Invoke-WingetInstallPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$WingetId,
        [Parameter(Mandatory)][string]$DisplayName
    )

    if (-not (Test-SkillCommandAvailable -CommandName 'winget')) {
        throw "winget is not available while installing '$DisplayName'. $(Get-WingetAppInstallerHelp)"
    }

    $args = @(
        'install',
        '--id', $WingetId,
        '-e',
        '--accept-package-agreements',
        '--accept-source-agreements'
    )
    $commandText = "winget $($args -join ' ')"
    if (-not $PSCmdlet.ShouldProcess($WingetId, "Install prerequisite '$DisplayName' via winget")) {
        Write-Host "WhatIf: $commandText"
        return
    }

    Write-Host "Installing prerequisite '$DisplayName' via winget ($WingetId)..."
    & winget @args
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0 -and $exitCode -ne -1978335189) {
        throw "winget install failed for '$DisplayName' ($WingetId) with exit code $exitCode. Command: $commandText"
    }
    Update-SessionPathFromRegistry
}

function Invoke-AstralUvScriptInstall {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $commandText = 'irm https://astral.sh/uv/install.ps1 | iex'
    if (-not $PSCmdlet.ShouldProcess('uv', 'Install uv via Astral install script')) {
        Write-Host "WhatIf: $commandText"
        return
    }

    Write-Host 'winget unavailable or failed; installing uv via Astral install script...'
    try {
        Invoke-Expression (Invoke-RestMethod -Uri 'https://astral.sh/uv/install.ps1')
    }
    catch {
        throw "Astral uv install script failed: $($_.Exception.Message)"
    }
    Update-SessionPathFromRegistry
    $uvLocal = Join-Path $env:USERPROFILE '.local\bin'
    if (Test-Path -LiteralPath $uvLocal -PathType Container) {
        if ($env:Path -notlike "*$uvLocal*") {
            $env:Path = "$uvLocal;$env:Path"
        }
    }
}

function Invoke-NpmGlobalInstall {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$PackageName,
        [Parameter(Mandatory)][string]$DisplayName
    )

    if (-not (Test-SkillCommandAvailable -CommandName 'npm')) {
        throw "npm is not available while installing '$DisplayName'. Install Node.js first."
    }

    $commandText = "npm install -g $PackageName"
    if (-not $PSCmdlet.ShouldProcess($PackageName, "Install prerequisite '$DisplayName' via npm -g")) {
        Write-Host "WhatIf: $commandText"
        return
    }

    Write-Host "Installing prerequisite '$DisplayName' via npm ($PackageName)..."
    & npm install -g $PackageName
    if ($LASTEXITCODE -ne 0) {
        throw "npm install -g failed for '$DisplayName' ($PackageName) with exit code $LASTEXITCODE."
    }
    Update-SessionPathFromRegistry
}

function Get-SelectedPackagePrerequisites {
    param(
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog
    )

    $seen = @{}
    foreach ($packageId in $PackageIds) {
        if (-not $Catalog.PackageById.ContainsKey($packageId)) {
            throw "Unknown Skill ID: $packageId"
        }
        $package = $Catalog.PackageById[$packageId]
        $prereqList = @()
        if ($package -is [hashtable] -and $package.ContainsKey('Prerequisites') -and $null -ne $package.Prerequisites) {
            $prereqList = @($package.Prerequisites)
        }
        elseif ($package.PSObject.Properties.Name -contains 'Prerequisites' -and $null -ne $package.Prerequisites) {
            $prereqList = @($package.Prerequisites)
        }

        foreach ($prereq in $prereqList) {
            if ($null -eq $prereq) { continue }
            $id = [string]$prereq.Id
            if ([string]::IsNullOrWhiteSpace($id) -or $seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            Write-Output $prereq
        }
    }
}

function Get-PrerequisiteInstallPlan {
    param(
        [AllowNull()]
        [AllowEmptyCollection()]
        [object]$Prerequisites
    )

    $items = @()
    if ($null -ne $Prerequisites) {
        $items = @($Prerequisites)
    }

    foreach ($prereq in $items) {
        if ($null -eq $prereq) { continue }
        if ($prereq -is [System.Array] -and -not ($prereq -is [hashtable])) { continue }

        $hasCheck = ($prereq -is [hashtable] -and $prereq.ContainsKey('CheckCommand')) -or
            ($prereq.PSObject.Properties.Name -contains 'CheckCommand')
        if (-not $hasCheck) { continue }

        $checkCommands = @($prereq.CheckCommand)
        $hasAlt = ($prereq -is [hashtable] -and $prereq.ContainsKey('AlternateCommands') -and $null -ne $prereq.AlternateCommands) -or
            (($prereq.PSObject.Properties.Name -contains 'AlternateCommands') -and $null -ne $prereq.AlternateCommands)
        if ($hasAlt) {
            $checkCommands += @($prereq.AlternateCommands)
        }

        $available = $false
        foreach ($cmd in $checkCommands) {
            if (Test-SkillCommandAvailable -CommandName $cmd) {
                $available = $true
                break
            }
        }
        if ($available) { continue }

        $method = 'Unknown'
        $npmPackage = $null
        $wingetId = $null
        $fallback = $null
        $displayName = [string]$prereq.Id
        if ($prereq -is [hashtable]) {
            if ($prereq.ContainsKey('NpmPackage')) { $npmPackage = $prereq.NpmPackage }
            if ($prereq.ContainsKey('WingetId')) { $wingetId = $prereq.WingetId }
            if ($prereq.ContainsKey('Fallback')) { $fallback = $prereq.Fallback }
            if ($prereq.ContainsKey('DisplayName')) { $displayName = [string]$prereq.DisplayName }
        }
        else {
            if ($prereq.PSObject.Properties.Name -contains 'NpmPackage') { $npmPackage = $prereq.NpmPackage }
            if ($prereq.PSObject.Properties.Name -contains 'WingetId') { $wingetId = $prereq.WingetId }
            if ($prereq.PSObject.Properties.Name -contains 'Fallback') { $fallback = $prereq.Fallback }
            if ($prereq.PSObject.Properties.Name -contains 'DisplayName') { $displayName = [string]$prereq.DisplayName }
        }

        if (-not [string]::IsNullOrWhiteSpace([string]$npmPackage)) {
            $method = "npm install -g $npmPackage"
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$wingetId)) {
            $method = "winget install --id $wingetId"
            if ($fallback -eq 'AstralUvScript') {
                $method += ' (fallback: Astral uv script)'
            }
        }
        elseif ($fallback -eq 'AstralUvScript') {
            $method = 'Astral uv install script'
        }

        Write-Output ([pscustomobject]@{
                Id = $prereq.Id
                DisplayName = $displayName
                Method = $method
                Prerequisite = $prereq
            })
    }
}

function Ensure-SkillPrerequisite {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Prerequisite
    )

    if (-not ($Prerequisite -is [hashtable])) {
        throw "Prerequisite must be a hashtable. Got: $($Prerequisite.GetType().FullName)"
    }

    $displayName = if ($Prerequisite.ContainsKey('DisplayName')) { $Prerequisite.DisplayName } else { $Prerequisite.Id }
    $checkCommands = @($Prerequisite.CheckCommand)
    if ($Prerequisite.ContainsKey('AlternateCommands') -and $null -ne $Prerequisite.AlternateCommands) {
        $checkCommands += @($Prerequisite.AlternateCommands)
    }

    foreach ($cmd in $checkCommands) {
        if (Test-SkillCommandAvailable -CommandName $cmd) {
            Write-Host "Prerequisite OK: $displayName ($cmd)"
            return
        }
    }

    if ($Prerequisite.ContainsKey('NpmPackage') -and -not [string]::IsNullOrWhiteSpace([string]$Prerequisite.NpmPackage)) {
        if (-not (Test-SkillCommandAvailable -CommandName 'npm')) {
            Ensure-SkillPrerequisite -Prerequisite @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
            }
        }
        Invoke-NpmGlobalInstall -PackageName $Prerequisite.NpmPackage -DisplayName $displayName
    }
    elseif ($Prerequisite.ContainsKey('WingetId') -and -not [string]::IsNullOrWhiteSpace([string]$Prerequisite.WingetId)) {
        try {
            Invoke-WingetInstallPackage -WingetId $Prerequisite.WingetId -DisplayName $displayName
        }
        catch {
            if ($Prerequisite.ContainsKey('Fallback') -and $Prerequisite.Fallback -eq 'AstralUvScript') {
                Write-Host $_.Exception.Message -ForegroundColor Yellow
                Invoke-AstralUvScriptInstall
            }
            else {
                throw
            }
        }
    }
    elseif ($Prerequisite.ContainsKey('Fallback') -and $Prerequisite.Fallback -eq 'AstralUvScript') {
        Invoke-AstralUvScriptInstall
    }
    else {
        throw "No install method configured for prerequisite '$displayName'."
    }

    Update-SessionPathFromRegistry
    $stillMissing = $true
    foreach ($cmd in $checkCommands) {
        if (Test-SkillCommandAvailable -CommandName $cmd) {
            $stillMissing = $false
            Write-Host "Prerequisite installed: $displayName ($cmd)"
            break
        }
    }
    if ($stillMissing) {
        throw "Prerequisite '$displayName' was installed but commands ($($checkCommands -join ', ')) are still not on PATH. Open a new terminal and re-run Manage-Skills.ps1."
    }
}

function Ensure-SkillPrerequisites {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog,
        [switch]$SkipBootstrap
    )

    $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds $PackageIds -Catalog $Catalog)
    if ($prereqs.Count -eq 0) {
        return
    }

    $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
    if ($plan.Count -eq 0) {
        Write-Host 'All package prerequisites are already available.'
        return
    }

    Write-Host 'Missing prerequisites:' -ForegroundColor Yellow
    foreach ($item in $plan) {
        Write-Host ("  {0}: {1}" -f $item.DisplayName, $item.Method) -ForegroundColor Yellow
    }

    if ($SkipBootstrap) {
        $names = @($plan | ForEach-Object { $_.DisplayName })
        throw "Missing prerequisites and -SkipBootstrap was specified: $($names -join ', ')"
    }

    $ordered = @($plan | Sort-Object {
            $p = $_.Prerequisite
            $hasNpm = ($p -is [hashtable] -and $p.ContainsKey('NpmPackage') -and $p.NpmPackage) -or
                (($p.PSObject.Properties.Name -contains 'NpmPackage') -and $p.NpmPackage)
            if ($hasNpm) { 1 } else { 0 }
        })

    foreach ($item in $ordered) {
        Ensure-SkillPrerequisite -Prerequisite $item.Prerequisite
    }
}
