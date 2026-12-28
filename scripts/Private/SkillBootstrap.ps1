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

function Invoke-NativeCommandMergedOutput {
    param(
        [Parameter(Mandatory)][string]$CommandName,
        [string[]]$Arguments = @()
    )
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    try {
        $lines = @(& $CommandName @Arguments 2>&1)
        $exitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
    }
    finally {
        $ErrorActionPreference = $prevPref
    }
    $text = (($lines | ForEach-Object {
        if ($_ -is [Management.Automation.ErrorRecord]) { $_.ToString() } else { [string]$_ }
    }) -join [Environment]::NewLine).Trim()
    return [pscustomobject]@{
        ExitCode = $exitCode
        Output = $text
    }
}

function Get-SkillCommandVersion {
    param([Parameter(Mandatory)][string]$CommandName)
    if (-not (Test-SkillCommandAvailable -CommandName $CommandName)) {
        return $null
    }
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = switch ($CommandName.ToLowerInvariant()) {
            'node' { (& node -v 2>$null) -join ' ' }
            'uv' { (& uv --version 2>$null) -join ' ' }
            'codegraph' { (& codegraph --version 2>$null) -join ' ' }
            default { (& $CommandName --version 2>$null) -join ' ' }
        }
        $match = [regex]::Match([string]$raw, '(\d+)\.(\d+)(?:\.(\d+))?')
        if (-not $match.Success) { return $null }
        $patch = if ($match.Groups[3].Success) { [int]$match.Groups[3].Value } else { 0 }
        return [version]::new([int]$match.Groups[1].Value, [int]$match.Groups[2].Value, $patch)
    }
    catch {
        return $null
    }
    finally {
        $ErrorActionPreference = $prevPref
    }
}

function Get-PrerequisiteProperty {
    param(
        [Parameter(Mandatory)]$Prerequisite,
        [Parameter(Mandatory)][string]$Name
    )
    if ($Prerequisite -is [hashtable]) {
        if ($Prerequisite.ContainsKey($Name)) { return $Prerequisite[$Name] }
        return $null
    }
    if ($Prerequisite.PSObject.Properties.Name -contains $Name) {
        return $Prerequisite.$Name
    }
    return $null
}

function Copy-PrerequisiteHashtable {
    param([Parameter(Mandatory)]$Prerequisite)
    $copy = @{}
    if ($Prerequisite -is [hashtable]) {
        foreach ($key in $Prerequisite.Keys) { $copy[$key] = $Prerequisite[$key] }
    }
    else {
        foreach ($prop in $Prerequisite.PSObject.Properties) { $copy[$prop.Name] = $prop.Value }
    }
    return $copy
}

function ConvertTo-SkillVersionOrNull {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [version]) { return $Value }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $match = [regex]::Match($text, '(\d+)\.(\d+)(?:\.(\d+))?')
    if (-not $match.Success) { return $null }
    $patch = if ($match.Groups[3].Success) { [int]$match.Groups[3].Value } else { 0 }
    return [version]::new([int]$match.Groups[1].Value, [int]$match.Groups[2].Value, $patch)
}

function Invoke-WingetUpgradeOrInstallPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$WingetId,
        [Parameter(Mandatory)][string]$DisplayName
    )

    if (-not (Test-SkillCommandAvailable -CommandName 'winget')) {
        throw "winget is not available while upgrading '$DisplayName'. $(Get-WingetAppInstallerHelp)"
    }

    $args = @(
        'upgrade',
        '--id', $WingetId,
        '-e',
        '--accept-package-agreements',
        '--accept-source-agreements'
    )
    $commandText = "winget $($args -join ' ')"
    if (-not $PSCmdlet.ShouldProcess($WingetId, "Upgrade prerequisite '$DisplayName' via winget")) {
        Write-Host "WhatIf: $commandText"
        return
    }

    Write-Host "Upgrading prerequisite '$DisplayName' via winget ($WingetId)..."
    & winget @args
    $exitCode = $LASTEXITCODE
    # -1978335189: already up to date / no applicable upgrade found
    if ($exitCode -eq 0 -or $exitCode -eq -1978335189) {
        Update-SessionPathFromRegistry
        return
    }
    Invoke-WingetInstallPackage -WingetId $WingetId -DisplayName $DisplayName
}

function Test-IsProcessElevated {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $false
    }
}

function Invoke-NvmNodeUpgrade {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][version]$MinVersion,
        [switch]$NonInteractive,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    if (-not (Test-SkillCommandAvailable -CommandName 'nvm')) {
        return $false
    }

    $targetMajor = $MinVersion.Major
    $findInstalled = {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $listLines = @(& nvm list 2>$null)
        }
        finally {
            $ErrorActionPreference = $prevPref
        }
        $versions = @()
        foreach ($line in $listLines) {
            if ([string]$line -match '(\d+)\.(\d+)\.(\d+)') {
                $ver = [version]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
                if ($ver -ge $MinVersion) { $versions += $ver }
            }
        }
        return @($versions | Sort-Object -Descending)
    }

    $candidates = @(& $findInstalled)
    if ($candidates.Count -eq 0) {
        if (-not $PSCmdlet.ShouldProcess("Node.js $targetMajor", "Install Node.js $targetMajor via nvm")) {
            Write-Host "WhatIf: nvm install $targetMajor"
            return $true
        }
        Write-Host "Installing Node.js $targetMajor via nvm..."
        & nvm install $targetMajor
        if ($LASTEXITCODE -ne 0) {
            Write-Host "nvm install $targetMajor failed with exit code $LASTEXITCODE." -ForegroundColor Yellow
            return $false
        }
        $candidates = @(& $findInstalled)
        if ($candidates.Count -eq 0) {
            Write-Host "Installed Node.js via nvm, but no version >= $MinVersion was found." -ForegroundColor Yellow
            return $false
        }
    }

    $selected = $candidates[0].ToString()
    if (-not $PSCmdlet.ShouldProcess("Node.js $selected", "Switch active Node.js version via nvm")) {
        Write-Host "WhatIf: nvm use $selected"
        return $true
    }

    # nvm-windows の nvm use は非昇格シェルで内部 UAC 昇格待ちになって停止するため、
    # 非インタラクティブ実行時は事前に権限を判定し、未昇格なら即座に手動コマンドを案内して継続する。
    $isElevated = Test-IsProcessElevated
    if (-not $isElevated -and $NonInteractive) {
        $msg = "Node.js $selected は導入済みですが切替に管理者権限が必要です。管理者 PowerShell で nvm use $selected を実行する"
        Write-Host $msg -ForegroundColor Yellow
        if ($null -ne $Notices) { $Notices.Add($msg) }
        return $false
    }

    if ($isElevated) {
        Write-Host "Switching Node.js to $selected via nvm..."
        [void](Invoke-NativeCommandMergedOutput -CommandName 'nvm' -Arguments @('use', $selected))
        Update-SessionPathFromRegistry
        $currentVer = Get-SkillCommandVersion -CommandName 'node'
        if ($null -ne $currentVer -and $currentVer -ge $MinVersion) {
            return $true
        }
    }
    else {
        Write-Host "Requesting administrator elevation for: nvm use $selected" -ForegroundColor Yellow
        try {
            Start-Process -FilePath 'nvm' -ArgumentList @('use', $selected) -Verb RunAs -Wait
            Update-SessionPathFromRegistry
            $currentVer = Get-SkillCommandVersion -CommandName 'node'
            if ($null -ne $currentVer -and $currentVer -ge $MinVersion) {
                return $true
            }
        }
        catch {
            Write-Host ("Elevated nvm use failed: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
        }
    }

    $fallbackMsg = "Node.js がまだ $MinVersion 未満です。管理者 PowerShell で nvm use $selected を実行する"
    Write-Host $fallbackMsg -ForegroundColor Yellow
    if ($null -ne $Notices) { $Notices.Add($fallbackMsg) }
    return $false
}

function Invoke-UvSelfUpgrade {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    if (-not (Test-SkillCommandAvailable -CommandName 'uv')) {
        return
    }

    if (-not $PSCmdlet.ShouldProcess('uv', 'Upgrade uv and serena-agent tool')) {
        Write-Host 'WhatIf: uv self update'
        Write-Host 'WhatIf: uv tool upgrade serena-agent'
        return
    }

    Write-Host 'Updating uv (uv self update)...'
    $uvRes = Invoke-NativeCommandMergedOutput -CommandName 'uv' -Arguments @('self', 'update')
    $uvOutput = $uvRes.Output
    if ($uvRes.ExitCode -ne 0) {
        $isLocked = ($uvOutput -match 'being used by another process|Access is denied|プロセスはファイルにアクセスできません')
        $msg = if ($isLocked) {
            'AI アプリが uv/uvx を使用中のため uv self update を保留しました。アプリを閉じて Update-AiEnvironment.bat（または uv self update）を再実行する'
        }
        else {
            "uv self update が終了コード $($uvRes.ExitCode) で完了しませんでした。AI アプリを閉じて uv self update を再実行する"
        }
        Write-Host $msg -ForegroundColor Yellow
        if ($null -ne $Notices) { $Notices.Add($msg) }
    }
    else {
        Write-Host 'uv updated successfully.'
    }

    $toolListRes = Invoke-NativeCommandMergedOutput -CommandName 'uv' -Arguments @('tool', 'list')
    if ($toolListRes.Output -match '(?m)^serena-agent\b') {
        Write-Host 'Updating serena-agent (uv tool upgrade serena-agent)...'
        $toolRes = Invoke-NativeCommandMergedOutput -CommandName 'uv' -Arguments @('tool', 'upgrade', 'serena-agent')
        if ($toolRes.ExitCode -ne 0) {
            $msg = "uv tool upgrade serena-agent が終了コード $($toolRes.ExitCode) で完了しませんでした。AI アプリを閉じて再実行する"
            Write-Host $msg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($msg) }
        }
        else {
            Write-Host 'serena-agent updated successfully.'
        }
    }
}

function Get-SelectedPackagePrerequisites {
    param(
        [Parameter(Mandatory)][string[]]$PackageIds,
        [Parameter(Mandatory)]$Catalog
    )

    $merged = [ordered]@{}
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
            $id = [string](Get-PrerequisiteProperty -Prerequisite $prereq -Name 'Id')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            if (-not $merged.Contains($id)) {
                $merged[$id] = Copy-PrerequisiteHashtable -Prerequisite $prereq
                continue
            }

            $existing = $merged[$id]
            $existingMin = ConvertTo-SkillVersionOrNull (Get-PrerequisiteProperty -Prerequisite $existing -Name 'MinVersion')
            $incomingMin = ConvertTo-SkillVersionOrNull (Get-PrerequisiteProperty -Prerequisite $prereq -Name 'MinVersion')
            if ($null -ne $incomingMin -and ($null -eq $existingMin -or $incomingMin -gt $existingMin)) {
                $existing['MinVersion'] = $incomingMin.ToString()
            }
            if ([bool](Get-PrerequisiteProperty -Prerequisite $prereq -Name 'UpgradeOnReinstall')) {
                $existing['UpgradeOnReinstall'] = $true
            }
            $incomingSelf = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'SelfUpgrade'
            if (-not [string]::IsNullOrWhiteSpace([string]$incomingSelf) -and [string]::IsNullOrWhiteSpace([string](Get-PrerequisiteProperty -Prerequisite $existing -Name 'SelfUpgrade'))) {
                $existing['SelfUpgrade'] = [string]$incomingSelf
            }
        }
    }

    foreach ($value in $merged.Values) {
        Write-Output $value
    }
}

function Get-PrerequisiteInstallPlan {
    param(
        [AllowNull()]
        [AllowEmptyCollection()]
        [object]$Prerequisites,
        [ValidateSet('Install', 'Reinstall')]
        [string]$Action = 'Install'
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
        $altCommands = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'AlternateCommands'
        if ($null -ne $altCommands) {
            $checkCommands += @($altCommands)
        }

        $available = $false
        foreach ($cmd in $checkCommands) {
            if (Test-SkillCommandAvailable -CommandName $cmd) {
                $available = $true
                break
            }
        }

        $npmPackage = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'NpmPackage'
        $wingetId = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'WingetId'
        $fallback = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'Fallback'
        $minVersion = ConvertTo-SkillVersionOrNull (Get-PrerequisiteProperty -Prerequisite $prereq -Name 'MinVersion')
        $upgradeOnReinstall = [bool](Get-PrerequisiteProperty -Prerequisite $prereq -Name 'UpgradeOnReinstall')
        $selfUpgrade = [string](Get-PrerequisiteProperty -Prerequisite $prereq -Name 'SelfUpgrade')
        $rawDisplay = Get-PrerequisiteProperty -Prerequisite $prereq -Name 'DisplayName'
        $displayName = if ($null -ne $rawDisplay) { [string]$rawDisplay } else { [string]$prereq.Id }

        $reason = $null
        $currentVersion = $null
        if (-not $available) {
            $reason = 'Missing'
        }
        elseif ($null -ne $minVersion) {
            $currentVersion = Get-SkillCommandVersion -CommandName ([string]$prereq.CheckCommand)
            if ($null -ne $currentVersion -and $currentVersion -lt $minVersion) {
                $reason = 'Outdated'
            }
        }

        if ($null -eq $reason -and $Action -eq 'Reinstall' -and $upgradeOnReinstall) {
            $reason = 'Upgrade'
        }

        if ($null -eq $reason) { continue }

        $method = 'Unknown'
        if ($reason -eq 'Outdated' -and [string]$prereq.Id -eq 'node' -and $null -ne $minVersion) {
            if (Test-SkillCommandAvailable -CommandName 'nvm') {
                $method = "nvm install $($minVersion.Major) && nvm use $($minVersion.Major)"
            }
            elseif (-not [string]::IsNullOrWhiteSpace([string]$wingetId)) {
                $method = "winget upgrade --id $wingetId"
            }
        }
        elseif ($reason -eq 'Upgrade') {
            if (-not [string]::IsNullOrWhiteSpace([string]$npmPackage)) {
                $method = "npm install -g $npmPackage@latest"
            }
            elseif ($selfUpgrade -eq 'UvSelfUpdate') {
                $method = 'uv self update'
            }
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$npmPackage)) {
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
                Reason = $reason
                CurrentVersion = $currentVersion
                MinVersion = $minVersion
                Method = $method
                Prerequisite = $prereq
            })
    }
}

function Ensure-SkillPrerequisite {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]$Prerequisite,
        [ValidateSet('Install', 'Reinstall')]
        [string]$Action = 'Install',
        [switch]$NonInteractive,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    if (-not ($Prerequisite -is [hashtable])) {
        throw "Prerequisite must be a hashtable. Got: $($Prerequisite.GetType().FullName)"
    }

    $displayName = if ($Prerequisite.ContainsKey('DisplayName')) { $Prerequisite.DisplayName } else { $Prerequisite.Id }
    $checkCommands = @($Prerequisite.CheckCommand)
    if ($Prerequisite.ContainsKey('AlternateCommands') -and $null -ne $Prerequisite.AlternateCommands) {
        $checkCommands += @($Prerequisite.AlternateCommands)
    }

    $availableCmd = $null
    foreach ($cmd in $checkCommands) {
        if (Test-SkillCommandAvailable -CommandName $cmd) {
            $availableCmd = $cmd
            break
        }
    }

    $minVersion = ConvertTo-SkillVersionOrNull (Get-PrerequisiteProperty -Prerequisite $Prerequisite -Name 'MinVersion')
    $upgradeOnReinstall = [bool](Get-PrerequisiteProperty -Prerequisite $Prerequisite -Name 'UpgradeOnReinstall')
    $selfUpgrade = [string](Get-PrerequisiteProperty -Prerequisite $Prerequisite -Name 'SelfUpgrade')

    if ($null -ne $availableCmd) {
        $currentVersion = if ($null -ne $minVersion) { Get-SkillCommandVersion -CommandName ([string]$Prerequisite.CheckCommand) } else { $null }
        if ($null -ne $minVersion -and $null -ne $currentVersion -and $currentVersion -lt $minVersion) {
            if ([string]$Prerequisite.Id -eq 'node') {
                $nvmOk = $false
                if (Test-SkillCommandAvailable -CommandName 'nvm') {
                    $nvmOk = Invoke-NvmNodeUpgrade -MinVersion $minVersion -NonInteractive:$NonInteractive -Notices $Notices
                }
                if (-not $nvmOk -and -not (Test-SkillCommandAvailable -CommandName 'nvm') -and $Prerequisite.ContainsKey('WingetId') -and $Prerequisite.WingetId) {
                    Invoke-WingetUpgradeOrInstallPackage -WingetId $Prerequisite.WingetId -DisplayName $displayName
                }
                return
            }
            elseif ($Prerequisite.ContainsKey('WingetId') -and $Prerequisite.WingetId) {
                Invoke-WingetUpgradeOrInstallPackage -WingetId $Prerequisite.WingetId -DisplayName $displayName
                return
            }
        }
        elseif ($Action -eq 'Reinstall' -and $upgradeOnReinstall) {
            if ($Prerequisite.ContainsKey('NpmPackage') -and -not [string]::IsNullOrWhiteSpace([string]$Prerequisite.NpmPackage)) {
                Invoke-NpmGlobalInstall -PackageName "$($Prerequisite.NpmPackage)@latest" -DisplayName $displayName
                return
            }
            elseif ($selfUpgrade -eq 'UvSelfUpdate') {
                Invoke-UvSelfUpgrade -Notices $Notices
                return
            }
        }
        else {
            Write-Host "Prerequisite OK: $displayName ($availableCmd)"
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
            } -NonInteractive:$NonInteractive -Notices $Notices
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
        [ValidateSet('Install', 'Reinstall')]
        [string]$Action = 'Install',
        [switch]$SkipBootstrap,
        [switch]$NonInteractive,
        [AllowNull()][Collections.Generic.List[string]]$Notices = $null
    )

    $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds $PackageIds -Catalog $Catalog)
    if ($prereqs.Count -eq 0) {
        return
    }

    $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs -Action $Action)
    if ($plan.Count -eq 0) {
        Write-Host 'All package prerequisites are already available.'
        return
    }

    $missing = @($plan | Where-Object { $_.Reason -eq 'Missing' })
    $updates = @($plan | Where-Object { $_.Reason -ne 'Missing' })

    if ($missing.Count -gt 0) {
        Write-Host 'Missing prerequisites:' -ForegroundColor Yellow
        foreach ($item in $missing) {
            Write-Host ("  {0}: {1}" -f $item.DisplayName, $item.Method) -ForegroundColor Yellow
        }
    }
    if ($updates.Count -gt 0) {
        Write-Host 'Prerequisite updates:' -ForegroundColor Yellow
        foreach ($item in $updates) {
            $verNote = if ($null -ne $item.CurrentVersion -and $null -ne $item.MinVersion) { " ($($item.CurrentVersion) -> >= $($item.MinVersion))" } else { '' }
            Write-Host ("  {0}{1}: {2}" -f $item.DisplayName, $verNote, $item.Method) -ForegroundColor Yellow
        }
    }

    if ($SkipBootstrap) {
        if ($missing.Count -gt 0) {
            $names = @($missing | ForEach-Object { $_.DisplayName })
            throw "Missing prerequisites and -SkipBootstrap was specified: $($names -join ', ')"
        }
        foreach ($item in $updates) {
            $msg = "Skipped prerequisite update (-SkipBootstrap): $($item.DisplayName) -> $($item.Method)"
            Write-Host $msg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($msg) }
        }
        return
    }

    $ordered = @($plan | Sort-Object {
            $p = $_.Prerequisite
            $hasNpm = ($p -is [hashtable] -and $p.ContainsKey('NpmPackage') -and $p.NpmPackage) -or
                (($p.PSObject.Properties.Name -contains 'NpmPackage') -and $p.NpmPackage)
            if ($hasNpm) { 1 } else { 0 }
        })

    foreach ($item in $ordered) {
        Ensure-SkillPrerequisite -Prerequisite $item.Prerequisite -Action $Action -NonInteractive:$NonInteractive -Notices $Notices
    }
}
