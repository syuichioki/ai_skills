[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$SkipCliUpdate,
    [switch]$SkipSkillSync,
    [switch]$NonInteractive,
    [switch]$NoBackup,
    [switch]$CloseRunningApps,
    [switch]$SkipCloseApps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'Private\SkillManager.ps1')

$destinationRoot = [IO.Path]::GetFullPath($DestinationRoot)
$isRealProfile = Test-IsRealUserProfileRoot -DestinationRoot $destinationRoot
$notices = [Collections.Generic.List[string]]::new()
$backupRoot = Join-Path $destinationRoot ('.codex\backups\ai_skills\env-update-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$backupContext = @{}

Write-Host '=== AI Environment Update ===' -ForegroundColor Cyan
Write-Host ("Repository:  {0}" -f $repositoryRoot)
Write-Host ("Destination: {0}" -f $destinationRoot)

# 0. 起動中の AI アプリ（デスクトップ本体）の事前確認・安全終了
$shutdownResult = Invoke-AiAppShutdownPrompt -Targets @('Antigravity', 'Cursor', 'Codex') -DestinationRoot $destinationRoot -NonInteractive:$NonInteractive -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps -WhatIf:$WhatIfPreference -Notices $notices
if ($shutdownResult.Action -eq 'Canceled') {
    return
}

$syncedTargets = [Collections.Generic.List[string]]::new()
$syncedPackageIds = [Collections.Generic.List[string]]::new()
$restartedTargets = @()

try {
# 1. Node.js >= 24.15.0 の確認・自動導入／切替
$requiredNode = [version]'24.15.0'
$nodeVer = Get-SkillCommandVersion -CommandName 'node'
if ($null -eq $nodeVer -or $nodeVer -lt $requiredNode) {
    $currentText = if ($null -eq $nodeVer) { 'not installed' } else { $nodeVer.ToString() }
    Write-Host ("Node.js {0} is below required >= {1}." -f $currentText, $requiredNode) -ForegroundColor Yellow
    if ($isRealProfile) {
        if (Test-SkillCommandAvailable -CommandName 'nvm') {
            [void](Invoke-NvmNodeUpgrade -MinVersion $requiredNode -NonInteractive:$NonInteractive -Notices $notices)
        }
        elseif (Test-SkillCommandAvailable -CommandName 'winget') {
            if ($PSCmdlet.ShouldProcess('OpenJS.NodeJS.LTS', 'Upgrade or install Node.js LTS via winget')) {
                Invoke-WingetUpgradeOrInstallPackage -WingetId 'OpenJS.NodeJS.LTS' -DisplayName 'Node.js'
            }
            else {
                Write-Host 'WhatIf: winget upgrade --id OpenJS.NodeJS.LTS'
            }
        }
        else {
            $msg = "Install Node.js >= $requiredNode (https://nodejs.org) so context-mode v2 runs all tools."
            Write-Host $msg -ForegroundColor Yellow
            $notices.Add($msg)
        }
    }
    else {
        Write-Host ("  Non-profile destination; skipping Node.js system upgrade (current: {0})." -f $currentText)
    }
}
else {
    Write-Host ("Node.js OK: {0}" -f $nodeVer) -ForegroundColor Green
}

# 2. グローバル CLI / MCP / Skill の一括更新
if (-not $SkipCliUpdate) {
    Write-Host "`n--- CLI / MCP / Skill Updates ---" -ForegroundColor Cyan

    if (Test-SkillCommandAvailable -CommandName 'npm') {
        $globalTargets = @('context-mode', '@colbymchenry/codegraph', '@openai/codex', '@upstash/context7-mcp', '@google/gemini-cli')
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $installedJson = (& npm list -g --depth=0 --json 2>$null | Out-String)
        }
        finally {
            $ErrorActionPreference = $prevPref
        }
        $installedDeps = @{}
        if (-not [string]::IsNullOrWhiteSpace($installedJson)) {
            try {
                $parsed = $installedJson | ConvertFrom-Json
                if ($parsed.PSObject.Properties.Name -contains 'dependencies' -and $null -ne $parsed.dependencies) {
                    foreach ($prop in $parsed.dependencies.PSObject.Properties) {
                        $installedDeps[$prop.Name] = $true
                    }
                }
            }
            catch {
                $installedDeps = @{}
            }
        }
        $npmSpecs = @($globalTargets | Where-Object { $_ -in @('context-mode', '@colbymchenry/codegraph') -or $installedDeps.ContainsKey($_) } | ForEach-Object { "$_@latest" })
        if ($npmSpecs.Count -gt 0) {
            if ($PSCmdlet.ShouldProcess(($npmSpecs -join ', '), 'Update global npm packages')) {
                Write-Host ("Updating global npm packages: {0}" -f ($npmSpecs -join ', '))
                & npm install -g @npmSpecs
                if ($LASTEXITCODE -ne 0) {
                    $msg = "npm グローバル更新が終了コード $LASTEXITCODE で完了しませんでした。AI アプリを閉じて再実行する"
                    Write-Host $msg -ForegroundColor Yellow
                    $notices.Add($msg)
                }
            }
            else {
                Write-Host ("WhatIf: npm install -g {0}" -f ($npmSpecs -join ' '))
            }
        }
    }

    if (Test-SkillCommandAvailable -CommandName 'agent') {
        if ($PSCmdlet.ShouldProcess('agent', 'Update Cursor CLI (agent update)')) {
            Write-Host 'Updating Cursor CLI (agent update)...'
            & agent update
            if ($LASTEXITCODE -ne 0) {
                $msg = "agent update exited with code $LASTEXITCODE."
                Write-Host $msg -ForegroundColor Yellow
                $notices.Add($msg)
            }
        }
        else {
            Write-Host 'WhatIf: agent update'
        }
    }

    if (Test-SkillCommandAvailable -CommandName 'uv') {
        Invoke-UvSelfUpgrade -Notices $notices
    }

    $hasImpeccable = (Test-Path -LiteralPath (Join-Path $destinationRoot '.agents\skills\impeccable') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.cursor\skills\impeccable') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\skills\impeccable') -PathType Container)
    if ($hasImpeccable -and (Test-SkillCommandAvailable -CommandName 'npx.cmd')) {
        if ($PSCmdlet.ShouldProcess('impeccable', 'Update global impeccable skills (--no-hooks)')) {
            Write-Host 'Updating global impeccable skill (--no-hooks)...'
            & npx.cmd -y impeccable@latest update --global -y --no-hooks
            if ($LASTEXITCODE -ne 0) {
                $msg = "impeccable update exited with code $LASTEXITCODE."
                Write-Host $msg -ForegroundColor Yellow
                $notices.Add($msg)
            }
        }
        else {
            Write-Host 'WhatIf: npx.cmd -y impeccable@latest update --global -y --no-hooks'
        }
    }
}

# 3. 導入済み ai_skills パッケージの自動再同期
if (-not $SkipSkillSync) {
    Write-Host "`n--- Sync Installed ai_skills Packages ---" -ForegroundColor Cyan
    $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
    foreach ($targetName in @('Antigravity', 'Cursor', 'Codex')) {
        $installedIds = @()
        foreach ($pkg in @($catalog.Packages)) {
            if (-not (Test-SkillPackageSupportsTarget -Package $pkg -Target $targetName)) { continue }
            $state = Get-SkillPackageState -Package $pkg -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target $targetName
            if ($state.State -ne 'NotInstalled') {
                $installedIds += [string]$pkg.Id
            }
        }
        if ($installedIds.Count -eq 0) {
            Write-Host ("[{0}] No installed packages." -f $targetName)
            continue
        }
        $syncedTargets.Add($targetName)
        foreach ($pidItem in $installedIds) {
            if (-not $syncedPackageIds.Contains($pidItem)) {
                $syncedPackageIds.Add($pidItem)
            }
        }
        Write-Host ("[{0}] Reinstalling: {1}" -f $targetName, ($installedIds -join ', '))
        if ($PSCmdlet.ShouldProcess($targetName, "Reinstall packages: $($installedIds -join ', ')")) {
            Invoke-SkillManagerOperation -Action Reinstall -PackageIds $installedIds -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target $targetName -Force -SkipBootstrap -SkipCloseApps -NoBackup:$NoBackup -NonInteractive:$NonInteractive -SuppressNextSteps
            if ($targetName -eq 'Codex' -and ($installedIds -contains 'mcp.context-mode') -and $isRealProfile) {
                [void](Invoke-ContextModeCodexSetup -DestinationRoot $destinationRoot -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices)
                if (($installedIds -contains 'mcp.codegraph') -or (Test-CodexCodeGraphInstalled -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Catalog $catalog)) {
                    Invoke-EnsureCodeGraphCodexHookSafely -DestinationRoot $destinationRoot -BackupRoot $backupRoot -BackupContext $backupContext -NoBackup:$NoBackup -Notices $notices
                }
            }
        }
    }
}

# 3.5. 3クライアント（Cursor / Codex / Antigravity）の MCP 設定内の平文シークレットを自動保護（-SkipSkillSync でも実行）
$secretTx = New-SkillTransaction -DestinationRoot $destinationRoot
$secretCommitted = $false
$secretRolledBack = $false
try {
    [void](Protect-McpPlaintextSecrets -DestinationRoot $destinationRoot -Transaction $secretTx -BackupRoot $backupRoot -BackupContext $backupContext -Targets @('Cursor', 'Codex', 'Antigravity') -NoBackup:$NoBackup -Notices $notices)
    $secretCommitted = $true
}
catch {
    $rollbackErrors = @(Restore-SkillTransaction -Transaction $secretTx)
    if ($rollbackErrors.Count -eq 0) {
        $secretRolledBack = $true
        throw
    }
    $rollbackDetails = ($rollbackErrors | ForEach-Object { "$($_.Path): $($_.Message)" }) -join '; '
    $safeErr = Format-RedactedSecretText -Text $_.Exception.Message
    $safeRollbackDetails = Format-RedactedSecretText -Text $rollbackDetails
    throw "平文シークレット保護に失敗しました: $safeErr ロールバックにも失敗したため確認してください: $($secretTx.Root) ($safeRollbackDetails)"
}
finally {
    if ($secretCommitted -or $secretRolledBack) {
        Remove-SkillTransaction -Transaction $secretTx
    }
}

# 4. CodeGraph インデックス同期（リポジトリに .codegraph が存在する場合）
$codegraphDir = Join-Path $repositoryRoot '.codegraph'
if ((Test-Path -LiteralPath $codegraphDir -PathType Container) -and (Test-SkillCommandAvailable -CommandName 'codegraph')) {
    Write-Host "`n--- CodeGraph Index Sync ---" -ForegroundColor Cyan
    if ($PSCmdlet.ShouldProcess($repositoryRoot, 'Run codegraph sync')) {
        Push-Location -LiteralPath $repositoryRoot
        try {
            & codegraph sync
            if ($LASTEXITCODE -ne 0) {
                $msg = "codegraph sync exited with code $LASTEXITCODE. You can run 'codegraph index' manually."
                Write-Host $msg -ForegroundColor Yellow
                $notices.Add($msg)
            }
        }
        finally {
            Pop-Location
        }
    }
    else {
        Write-Host 'WhatIf: codegraph sync'
    }
}

# 5. 自動ヘルスチェック
Write-Host "`n--- Health Checks ---" -ForegroundColor Cyan
foreach ($relJson in @('.gemini\config\mcp_config.json', '.cursor\mcp.json', '.cursor\hooks.json', '.codex\hooks.json')) {
    $jsonPath = Join-Path $destinationRoot $relJson
    if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) { continue }
    try {
        $null = Get-Content -Raw -LiteralPath $jsonPath | ConvertFrom-Json
        Write-Host ("  OK JSON: {0}" -f $relJson) -ForegroundColor Green
    }
    catch {
        $safeErr = Format-RedactedSecretText -Text $_.Exception.Message
        $msg = "Invalid JSON detected in ${relJson}: $safeErr"
        Write-Host "  $msg" -ForegroundColor Red
        $notices.Add($msg)
    }
}

$activeNodeVer = Get-SkillCommandVersion -CommandName 'node'
if ($null -ne $activeNodeVer -and $activeNodeVer -ge $requiredNode -and (Test-SkillCommandAvailable -CommandName 'context-mode')) {
    if ($isRealProfile -and -not $WhatIfPreference) {
        Write-Host '  Checking context-mode doctor --agents codex...'
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & context-mode doctor --agents codex 2>&1 | Out-Host
        }
        finally {
            $ErrorActionPreference = $prevPref
        }
    }
}
elseif ($null -ne $activeNodeVer -and $activeNodeVer -lt $requiredNode) {
    Write-Host ("  Note: Active Node.js is {0}; context-mode v2 requires >= {1}." -f $activeNodeVer, $requiredNode) -ForegroundColor Yellow
}

if (-not $WhatIfPreference) {
    try {
        $res = Invoke-WebRequest -Uri 'https://mcp.context7.com/mcp' -Method Options -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        Write-Host ("  OK Context7 Remote MCP reachable (HTTP {0})" -f $res.StatusCode) -ForegroundColor Green
    }
    catch {
        Write-Host ("  Note: Could not reach https://mcp.context7.com/mcp ({0})" -f $_.Exception.Message) -ForegroundColor Yellow
    }
}

if ($syncedPackageIds.Contains('mcp.browser-reader') -and -not $WhatIfPreference) {
    $notices.Add('Chrome/Edge で chrome://extensions/ を開き、Browser Reader 拡張の「再読み込み」を押す（未登録時は初回読み込み）')
}
}
finally {
    if (-not $WhatIfPreference -and @($shutdownResult.ClosedDesktopApps).Count -gt 0) {
        $restartedTargets = @(Restart-ClosedAiApps -ClosedDesktopApps $shutdownResult.ClosedDesktopApps -IncompleteTargets $shutdownResult.IncompleteTargets -Notices $notices)
    }
}

if ($WhatIfPreference) {
    Write-Host "`n=== Summary (WhatIf) ===" -ForegroundColor Cyan
    Write-Host 'WhatIf 実行のためファイルは変更していません。' -ForegroundColor Green
}
else {
    $finalItems = @(Get-EnvironmentPendingNotices -DestinationRoot $destinationRoot -Targets $syncedTargets.ToArray() -PackageIds $syncedPackageIds.ToArray() -ExtraNotices $notices.ToArray() -RestartedTargets $restartedTargets -SkipEnvironmentProbe:(-not $isRealProfile))
    Write-SkillNextStepsChecklist -Items $finalItems
}
