Set-StrictMode -Version Latest

function Get-BrowserReaderRootPath {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    return Join-Path ([IO.Path]::GetFullPath($DestinationRoot)) '.ai-skills\browser-reader'
}

function Test-IsLiveUserProfileDestination {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    if ([string]::IsNullOrWhiteSpace($env:USERPROFILE)) { return $false }
    $destFull = [IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\')
    $homeFull = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
    return $destFull.Equals($homeFull, [StringComparison]::OrdinalIgnoreCase)
}

function New-BrowserReaderRandomToken {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
    }
    finally {
        $rng.Dispose()
    }
    return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
}

function Test-ChromeExtensionRegistered {
    param(
        [Parameter(Mandatory)][string]$ExtensionPath,
        [string[]]$BrowserUserDataRoots = @()
    )
    $roots = @($BrowserUserDataRoots | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($roots.Count -eq 0) {
        if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { return $false }
        $roots = @(
            (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')
            (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data')
        )
    }

    $targetNormalized = [IO.Path]::GetFullPath($ExtensionPath).TrimEnd('\').ToLowerInvariant()
    foreach ($userData in $roots) {
        if (-not (Test-Path -LiteralPath $userData -PathType Container)) { continue }
        $profileDirs = @(Get-ChildItem -LiteralPath $userData -Directory -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -eq 'Default' -or $_.Name -like 'Profile *'
            })
        foreach ($profileDir in $profileDirs) {
            # Chrome / Edge のアンパック拡張は主に Secure Preferences に記録されるため両方を読み取り専用で確認する
            foreach ($fileName in @('Secure Preferences', 'Preferences')) {
                $prefsPath = Join-Path $profileDir.FullName $fileName
                if (-not (Test-Path -LiteralPath $prefsPath -PathType Leaf)) { continue }
                try {
                    $raw = [IO.File]::ReadAllText($prefsPath, [Text.Encoding]::UTF8)
                    $prefs = $raw | ConvertFrom-Json
                    if ($null -eq $prefs -or $null -eq $prefs.PSObject.Properties['extensions'] -or $null -eq $prefs.extensions) { continue }
                    if ($null -eq $prefs.extensions.PSObject.Properties['settings'] -or $null -eq $prefs.extensions.settings) { continue }
                    foreach ($prop in $prefs.extensions.settings.PSObject.Properties) {
                        $ext = $prop.Value
                        if ($null -eq $ext -or $null -eq $ext.PSObject.Properties['path'] -or [string]::IsNullOrWhiteSpace([string]$ext.path)) { continue }
                        try {
                            $extPath = [IO.Path]::GetFullPath([string]$ext.path).TrimEnd('\').ToLowerInvariant()
                            if ($extPath -eq $targetNormalized) { return $true }
                        }
                        catch {
                            continue
                        }
                    }
                }
                catch {
                    continue
                }
            }
        }
    }
    return $false
}

function Write-BrowserReaderExtensionInstallGuide {
    param(
        [Parameter(Mandatory)][string]$ExtensionDir,
        [switch]$CopyToClipboard
    )
    $copied = $false
    if ($CopyToClipboard) {
        try {
            if (Get-Command Set-Clipboard -ErrorAction SilentlyContinue) {
                Set-Clipboard -Value $ExtensionDir -ErrorAction SilentlyContinue
                $copied = $true
            }
        }
        catch {
            $copied = $false
        }
    }
    $pathLabel = if ($copied) { '配置パス（クリップボードへコピー済み）' } else { '配置パス' }
    Write-Host ''
    Write-Host '=== Browser Reader Chrome/Edge 拡張の初回読み込み（1回のみ） ===' -ForegroundColor Cyan
    Write-Host '公式 Chrome はセキュリティ制約によりローカル拡張のサイレント追加を禁止しています。'
    Write-Host "${pathLabel}: $ExtensionDir"
    Write-Host '1. Chrome（または Edge）で chrome://extensions/（edge://extensions/）を開く'
    Write-Host '2. 右上の「デベロッパー モード」を ON にする'
    Write-Host '3. 「パッケージ化されていない拡張機能を読み込む」を押して上記パスを選択する'
    Write-Host '※認証トークンとポートは config.local.json へ自動連携済みです（コピペ不要）。'
    Write-Host ''
}

function Get-BrowserReaderStartupReminder {
    param(
        [Parameter(Mandatory)][string]$DestinationRoot,
        [string[]]$BrowserUserDataRoots = @(),
        [switch]$AllowNonLiveDestination
    )
    if ((-not $AllowNonLiveDestination) -and (-not (Test-IsLiveUserProfileDestination -DestinationRoot $DestinationRoot))) {
        return [pscustomobject]@{
            NeedsExtensionLoad = $false
            ExtensionDir = $null
            ShortMessage = $null
        }
    }

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $extensionDir = Join-Path $root 'extension'
    $manifestPath = Join-Path $extensionDir 'manifest.json'
    $serverEntryPath = Join-Path $root 'server\mcp-stdio.mjs'
    if ((-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) -or (-not (Test-Path -LiteralPath $serverEntryPath -PathType Leaf))) {
        return [pscustomobject]@{
            NeedsExtensionLoad = $false
            ExtensionDir = $extensionDir
            ShortMessage = $null
        }
    }

    if (Test-ChromeExtensionRegistered -ExtensionPath $extensionDir -BrowserUserDataRoots $BrowserUserDataRoots) {
        return [pscustomobject]@{
            NeedsExtensionLoad = $false
            ExtensionDir = $extensionDir
            ShortMessage = $null
        }
    }

    return [pscustomobject]@{
        NeedsExtensionLoad = $true
        ExtensionDir = $extensionDir
        ShortMessage = 'Browser Reader拡張がChrome/Edge未登録です（初回読み込みが必要）'
    }
}

function Split-WindowsCommandLineTokens {
    param([AllowEmptyString()][string]$CommandLine)

    $tokens = [Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        return @()
    }

    $len = $CommandLine.Length
    $i = 0
    while ($i -lt $len) {
        while ($i -lt $len -and [char]::IsWhiteSpace($CommandLine[$i])) {
            $i++
        }
        if ($i -ge $len) { break }

        $sb = [Text.StringBuilder]::new()
        $inQuotes = $false
        while ($i -lt $len) {
            $ch = $CommandLine[$i]
            if ($ch -eq '\') {
                $bsCount = 0
                while ($i -lt $len -and $CommandLine[$i] -eq '\') {
                    $bsCount++
                    $i++
                }
                if ($i -lt $len -and $CommandLine[$i] -eq '"') {
                    $null = $sb.Append('\', [int][Math]::Floor($bsCount / 2))
                    if (($bsCount % 2) -eq 1) {
                        $null = $sb.Append('"')
                    }
                    else {
                        $inQuotes = -not $inQuotes
                    }
                    $i++
                }
                else {
                    $null = $sb.Append('\', $bsCount)
                }
                continue
            }
            if ($ch -eq '"') {
                $inQuotes = -not $inQuotes
                $i++
                continue
            }
            if (-not $inQuotes -and [char]::IsWhiteSpace($ch)) {
                break
            }
            $null = $sb.Append($ch)
            $i++
        }
        $tokens.Add($sb.ToString())
    }

    return $tokens.ToArray()
}

function Test-BrowserReaderBridgeProcessMatch {
    param(
        [string]$ProcessName,
        [string]$CommandLine,
        [Parameter(Mandatory)][string]$ExpectedRoot,
        [string]$StateBaseDir = $null,
        [string]$StateStartedAt = $null,
        [Nullable[DateTime]]$ProcessCreationDate = $null
    )

    if ([string]::IsNullOrWhiteSpace($ProcessName) -or ($ProcessName -ine 'node.exe')) {
        return $false
    }
    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        return $false
    }

    $normalizedRoot = [IO.Path]::GetFullPath($ExpectedRoot).TrimEnd('\')
    if (-not [string]::IsNullOrWhiteSpace($StateBaseDir)) {
        try {
            $normalizedStateRoot = [IO.Path]::GetFullPath($StateBaseDir).TrimEnd('\')
            if (-not $normalizedStateRoot.Equals($normalizedRoot, [StringComparison]::OrdinalIgnoreCase)) {
                return $false
            }
        }
        catch {
            return $false
        }
    }

    # 引数内の部分一致ではなく、Node.js が実行するエントリスクリプト位置のトークンを厳密に照合する
    $tokens = @(Split-WindowsCommandLineTokens -CommandLine $CommandLine)
    if ($tokens.Count -lt 2) {
        return $false
    }

    $valueFlags = @('-r', '--require', '--import', '--loader', '--env-file', '--conditions', '-C')
    $scriptArg = $null
    $i = 1
    while ($i -lt $tokens.Count) {
        $tok = [string]$tokens[$i]
        if ($tok -eq '--') {
            if (($i + 1) -lt $tokens.Count) {
                $scriptArg = [string]$tokens[$i + 1]
            }
            break
        }
        if ($tok -in @('-e', '--eval', '-p', '--print', '-c', '--check') -or
            $tok -like '-e=*' -or $tok -like '--eval=*' -or $tok -like '-p=*' -or $tok -like '--print=*') {
            return $false
        }
        if ($tok -in $valueFlags) {
            $i += 2
            continue
        }
        if ($tok.StartsWith('-')) {
            $i += 1
            continue
        }
        $scriptArg = $tok
        break
    }

    if ([string]::IsNullOrWhiteSpace($scriptArg)) {
        return $false
    }

    $expectedScript = [IO.Path]::GetFullPath((Join-Path $normalizedRoot 'server\bridge-server.mjs'))
    $normalizedScriptArg = $null
    try {
        $normalizedScriptArg = [IO.Path]::GetFullPath($scriptArg)
    }
    catch {
        return $false
    }
    if (-not $normalizedScriptArg.Equals($expectedScript, [StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }

    if ((-not [string]::IsNullOrWhiteSpace($StateStartedAt)) -and ($null -ne $ProcessCreationDate)) {
        $parsedStarted = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse($StateStartedAt, [ref]$parsedStarted)) {
            $creationUtc = $ProcessCreationDate.ToUniversalTime()
            if ($creationUtc -gt $parsedStarted.UtcDateTime.AddSeconds(5)) {
                return $false
            }
        }
    }

    return $true
}

function Stop-BrowserReaderBridge {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $runtimeDir = Join-Path $root 'runtime'
    $configPath = Join-Path $runtimeDir 'bridge-config.json'
    $statePath = Join-Path $runtimeDir 'bridge-state.json'

    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $cfg = [IO.File]::ReadAllText($configPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($null -ne $cfg.port -and -not [string]::IsNullOrWhiteSpace([string]$cfg.token)) {
                $uri = "http://127.0.0.1:$($cfg.port)/shutdown"
                $headers = @{ 'X-Bridge-Token' = [string]$cfg.token }
                $null = Invoke-RestMethod -Method Post -Uri $uri -Headers $headers -TimeoutSec 2 -ErrorAction Stop
                Start-Sleep -Milliseconds 150
            }
        }
        catch {
            # ブリッジ未起動時やタイムアウト時は無視して続行する
        }
    }

    # bridge-state.json に記録された PID が同一インストール先の node.exe かつ起動時刻整合性がある場合のみ停止する
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        try {
            $state = [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($null -ne $state -and $null -ne $state.PSObject.Properties['pid']) {
                $statePid = 0
                if ([int]::TryParse([string]$state.pid, [ref]$statePid) -and $statePid -gt 0) {
                    $stateBaseDir = if ($null -ne $state.PSObject.Properties['baseDir']) { [string]$state.baseDir } else { $null }
                    $stateStartedAt = if ($null -ne $state.PSObject.Properties['startedAt']) { [string]$state.startedAt } else { $null }
                    $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$statePid" -ErrorAction SilentlyContinue
                    if ($null -ne $proc) {
                        $creationDate = $null
                        if ($null -ne $proc.PSObject.Properties['CreationDate'] -and $proc.CreationDate -is [DateTime]) {
                            $creationDate = $proc.CreationDate
                        }
                        if (Test-BrowserReaderBridgeProcessMatch -ProcessName ([string]$proc.Name) -CommandLine ([string]$proc.CommandLine) -ExpectedRoot $root -StateBaseDir $stateBaseDir -StateStartedAt $stateStartedAt -ProcessCreationDate $creationDate) {
                            Stop-Process -Id $statePid -Force -ErrorAction SilentlyContinue
                            Start-Sleep -Milliseconds 100
                        }
                    }
                }
            }
        }
        catch {
            # state 破損時や CIM 利用不可環境ではスキップする
        }
        if (Test-Path -LiteralPath $statePath -PathType Leaf) {
            Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        }
    }

    # 応答しない bridge-server.mjs プロセスが残っていれば該当パス完全一致のみ停止する
    try {
        $procs = @(Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue | Where-Object {
                Test-BrowserReaderBridgeProcessMatch -ProcessName ([string]$_.Name) -CommandLine ([string]$_.CommandLine) -ExpectedRoot $root
            })
        foreach ($proc in $procs) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        # CIM 利用不可環境ではスキップする
    }
}

function Test-BrowserReaderRuntimeConfigValid {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $configPath = Join-Path $root 'runtime\bridge-config.json'
    $extConfigPath = Join-Path $root 'extension\config.local.json'

    if ((-not (Test-Path -LiteralPath $configPath -PathType Leaf)) -or (-not (Test-Path -LiteralPath $extConfigPath -PathType Leaf))) {
        return $false
    }

    try {
        $runtimeCfg = [IO.File]::ReadAllText($configPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $extCfg = [IO.File]::ReadAllText($extConfigPath, [Text.Encoding]::UTF8) | ConvertFrom-Json

        $rPortOk = ($runtimeCfg.PSObject.Properties['port'] -and ($runtimeCfg.port -is [int] -or $runtimeCfg.port -is [long]) -and $runtimeCfg.port -ge 1 -and $runtimeCfg.port -le 65535)
        $rTokenOk = ($runtimeCfg.PSObject.Properties['token'] -and ([string]$runtimeCfg.token) -match '^[0-9a-fA-F]{32,}$')
        $ePortOk = ($extCfg.PSObject.Properties['port'] -and ($extCfg.port -is [int] -or $extCfg.port -is [long]) -and $extCfg.port -ge 1 -and $extCfg.port -le 65535)
        $eTokenOk = ($extCfg.PSObject.Properties['token'] -and ([string]$extCfg.token) -match '^[0-9a-fA-F]{32,}$')
        if (-not ($rPortOk -and $rTokenOk -and $ePortOk -and $eTokenOk)) { return $false }

        # ブリッジ認証はバイト完全一致のため大文字・小文字も厳密に比較する
        return (([int]$runtimeCfg.port -eq [int]$extCfg.port) -and ([string]$runtimeCfg.token -ceq [string]$extCfg.token))
    }
    catch {
        return $false
    }
}

function Sync-BrowserReaderRuntimeFiles {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $runtimeDir = Join-Path $root 'runtime'
    $extensionDir = Join-Path $root 'extension'
    $configPath = Join-Path $runtimeDir 'bridge-config.json'
    $extConfigPath = Join-Path $extensionDir 'config.local.json'
    $utf8NoBom = [Text.UTF8Encoding]::new($false)

    $port = 17823
    $token = $null
    $createdAt = [DateTime]::UtcNow.ToString('o')
    $needsBridgeRestart = $false

    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $existing = [IO.File]::ReadAllText($configPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if (($existing.port -is [int] -or $existing.port -is [long]) -and $existing.port -ge 1 -and $existing.port -le 65535 -and ([string]$existing.token) -match '^[0-9a-fA-F]{32,}$') {
                $port = [int]$existing.port
                $token = [string]$existing.token
                if (-not [string]::IsNullOrWhiteSpace([string]$existing.createdAt)) {
                    $createdAt = [string]$existing.createdAt
                }
            }
            else {
                $needsBridgeRestart = $true
            }
        }
        catch {
            $token = $null
            $needsBridgeRestart = $true
        }
    }
    else {
        $needsBridgeRestart = $true
    }

    if ([string]::IsNullOrWhiteSpace($token)) {
        $token = New-BrowserReaderRandomToken
        $needsBridgeRestart = $true
    }

    if ($needsBridgeRestart) {
        # 旧トークンを保持したままの稼働中ブリッジを先に停止し、設定との食い違いを防ぐ
        Stop-BrowserReaderBridge -DestinationRoot $DestinationRoot
    }

    New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null
    $bridgeConfig = [ordered]@{
        port = $port
        token = $token
        createdAt = $createdAt
    }
    [IO.File]::WriteAllText($configPath, (($bridgeConfig | ConvertTo-Json -Depth 5) + "`n"), $utf8NoBom)

    if (Test-Path -LiteralPath $extensionDir -PathType Container) {
        $extConfig = [ordered]@{
            port = $port
            token = $token
        }
        [IO.File]::WriteAllText($extConfigPath, (($extConfig | ConvertTo-Json -Depth 5) + "`n"), $utf8NoBom)
    }
}

function Write-BrowserReaderPostInstallNotice {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    if (-not (Test-IsLiveUserProfileDestination -DestinationRoot $DestinationRoot)) {
        return
    }
    $extensionDir = Join-Path (Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot) 'extension'
    $registered = Test-ChromeExtensionRegistered -ExtensionPath $extensionDir
    if ($registered) {
        Write-Host 'Browser Reader: 拡張機能ファイルを更新しました。chrome://extensions/ で「再読み込み」を押すと反映されます。' -ForegroundColor Cyan
    }
    else {
        Write-BrowserReaderExtensionInstallGuide -ExtensionDir $extensionDir -CopyToClipboard
    }
}

function Initialize-BrowserReaderRuntime {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    Sync-BrowserReaderRuntimeFiles -DestinationRoot $DestinationRoot
    Write-BrowserReaderPostInstallNotice -DestinationRoot $DestinationRoot
}

function Remove-BrowserReaderRuntimeFiles {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $runtimeDir = Join-Path $root 'runtime'
    $extConfigPath = Join-Path $root 'extension\config.local.json'

    if (Test-Path -LiteralPath $extConfigPath -PathType Leaf) {
        Remove-Item -LiteralPath $extConfigPath -Force
    }
    if (Test-Path -LiteralPath $runtimeDir -PathType Container) {
        Remove-Item -LiteralPath $runtimeDir -Force -Recurse
    }

    $aiSkillsDir = Split-Path -Parent $root
    foreach ($dir in @($root, $aiSkillsDir)) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Get-ChildItem -LiteralPath $dir -Force | Select-Object -First 1)) {
            Remove-Item -LiteralPath $dir -Force
        }
    }
}

function Write-BrowserReaderPostUninstallNotice {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    if (Test-IsLiveUserProfileDestination -DestinationRoot $DestinationRoot) {
        Write-Host 'Browser Reader: ローカルブリッジ・トークン・拡張ファイルを削除しました。Chrome 側の一覧からカード自体を消す場合は chrome://extensions/ で「削除」を押してください。' -ForegroundColor Cyan
    }
}

function Remove-BrowserReaderRuntime {
    param([Parameter(Mandatory)][string]$DestinationRoot)
    Remove-BrowserReaderRuntimeFiles -DestinationRoot $DestinationRoot
    Write-BrowserReaderPostUninstallNotice -DestinationRoot $DestinationRoot
}
