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

function Read-BrowserReaderStopConfig {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $cfg = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($null -ne $cfg -and $cfg.PSObject.Properties['port'] -and $cfg.PSObject.Properties['token'] -and
            ($cfg.port -is [int] -or $cfg.port -is [long]) -and $cfg.port -ge 1 -and $cfg.port -le 65535 -and
            ([string]$cfg.token) -cmatch '^[0-9a-fA-F]{32,}$') {
            return [pscustomobject]@{ Port = [int]$cfg.port; Token = [string]$cfg.token }
        }
    }
    catch { }
    return $null
}

function Get-BrowserReaderProcessById {
    param([Parameter(Mandatory)][int]$ProcessId)

    try { return [Diagnostics.Process]::GetProcessById($ProcessId) }
    catch {
        if ($_.Exception.GetBaseException() -is [ArgumentException]) { return $null }
        throw
    }
}

function Test-BrowserReaderProcessExited {
    param([Parameter(Mandatory)][int]$ProcessId)

    $process = Get-BrowserReaderProcessById -ProcessId $ProcessId
    if ($null -eq $process) { return $true }
    try { return $process.HasExited }
    finally { $process.Dispose() }
}

function Get-BrowserReaderLoopbackPortState {
    param([Parameter(Mandatory)][int]$Port)

    $client = [Net.Sockets.TcpClient]::new()
    try {
        $task = $client.ConnectAsync([Net.IPAddress]::Loopback, $Port)
        if ($task.Wait(2500)) { return 'Open' }
        return 'Unknown'
    }
    catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -is [Net.Sockets.SocketException] -and $cause.SocketErrorCode -eq [Net.Sockets.SocketError]::ConnectionRefused) {
            return 'Closed'
        }
        return 'Unknown'
    }
    finally { $client.Dispose() }
}

function Invoke-BrowserReaderAuthenticatedShutdown {
    param(
        [Parameter(Mandatory)][int]$Port,
        [Parameter(Mandatory)][string]$Token,
        [int]$ExpectedProcessId = 0
    )

    $processId = 0
    $process = $null
    $matched = $false
    $stopped = $false
    try {
        $headers = @{ 'X-Bridge-Token' = $Token }
        $uri = "http://127.0.0.1:$Port"
        $health = Invoke-RestMethod -Method Get -Uri "$uri/health" -Headers $headers -TimeoutSec 2 -MaximumRedirection 0 -ErrorAction Stop
        if ($null -eq $health -or -not $health.PSObject.Properties['ok'] -or $health.ok -ne $true -or
            -not $health.PSObject.Properties['port'] -or $health.port -ne $Port -or
            -not $health.PSObject.Properties['pid'] -or -not [int]::TryParse([string]$health.pid, [ref]$processId) -or $processId -le 0 -or
            ($ExpectedProcessId -gt 0 -and $ExpectedProcessId -ne $processId)) {
            return [pscustomobject]@{ Matched = $false; Stopped = $false; ProcessId = 0 }
        }

        $matched = $true
        try {
            $process = Get-BrowserReaderProcessById -ProcessId $processId
            if ($null -eq $process -or $process.HasExited) {
                $stopped = $true
            }
            else {
                # Bind to the current process handle before asking the server to exit.
                $null = $process.Handle
            }
        }
        catch {
            # Process inspection may be restricted even when HTTP authentication works.
            if ($null -ne $process) { $process.Dispose(); $process = $null }
        }

        if (-not $stopped) {
            $response = Invoke-RestMethod -Method Post -Uri "$uri/shutdown" -Headers $headers -TimeoutSec 2 -MaximumRedirection 0 -ErrorAction Stop
            if ($null -ne $response -and $response.PSObject.Properties['ok'] -and $response.ok -eq $true) {
                if ($null -ne $process) { $stopped = $process.WaitForExit(2500) }
                else {
                    # The HTTP acknowledgement alone does not prove process exit.
                    for ($i = 0; $i -lt 25; $i++) {
                        Start-Sleep -Milliseconds 100
                        if (Test-BrowserReaderProcessExited -ProcessId $processId) {
                            $stopped = $true
                            break
                        }
                    }
                }
            }
        }
    }
    catch {
        # Authentication, HTTP or process inspection failed; CIM may still verify the process.
        if ($matched -and $null -ne $process) {
            try { $stopped = $process.HasExited } catch { }
        }
    }
    finally {
        if ($null -ne $process) { $process.Dispose() }
    }
    return [pscustomobject]@{ Matched = $matched; Stopped = $stopped; ProcessId = $processId }
}

function Stop-BrowserReaderVerifiedProcess {
    param([Parameter(Mandatory)]$CimProcess)

    $processId = [int]$CimProcess.ProcessId
    $process = Get-BrowserReaderProcessById -ProcessId $processId
    if ($null -eq $process) { return }
    try {
        if ($process.HasExited) { return }
        # Recheck the actual process instance, not only the PID from the CIM snapshot.
        $null = $process.Handle
        if (-not $CimProcess.PSObject.Properties['CreationDate'] -or $CimProcess.CreationDate -isnot [DateTime] -or
            $process.ProcessName -ine 'node' -or
            [Math]::Abs(($process.StartTime.ToUniversalTime() - $CimProcess.CreationDate.ToUniversalTime()).TotalSeconds) -gt 1) {
            throw "Browser Reader process identity changed or could not be verified (PID $processId)."
        }
        try { $process.Kill() }
        catch {
            if (-not $process.HasExited) { throw }
        }
        if (-not $process.WaitForExit(2500)) {
            throw "Browser Reader process did not exit (PID $processId)."
        }
    }
    finally { $process.Dispose() }
}

function Stop-BrowserReaderBridge {
    param([Parameter(Mandatory)][string]$DestinationRoot)

    $root = Get-BrowserReaderRootPath -DestinationRoot $DestinationRoot
    $configPath = Join-Path $root 'runtime\bridge-config.json'
    $statePath = Join-Path $root 'runtime\bridge-state.json'
    $extConfigPath = Join-Path $root 'extension\config.local.json'

    $configs = @(foreach ($path in @($configPath, $extConfigPath)) {
        $cfg = Read-BrowserReaderStopConfig -Path $path
        if ($null -ne $cfg) { $cfg }
    })
    $stateExists = Test-Path -LiteralPath $statePath -PathType Leaf
    $statePid = 0
    $statePort = 0
    $stateTrusted = $false
    if ($stateExists) {
        try {
            $state = [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($null -ne $state -and $state.PSObject.Properties['baseDir'] -and $state.PSObject.Properties['pid'] -and
                -not [string]::IsNullOrWhiteSpace([string]$state.baseDir) -and
                [IO.Path]::GetFullPath([string]$state.baseDir).TrimEnd('\').Equals($root.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -and
                [int]::TryParse([string]$state.pid, [ref]$statePid) -and $statePid -gt 0) {
                $stateTrusted = $true
                if ($state.PSObject.Properties['port'] -and
                    [int]::TryParse([string]$state.port, [ref]$statePort) -and $statePort -ge 1 -and $statePort -le 65535) {
                    # A trusted state file can supply the old port even if bridge-config.json was lost.
                }
                else { $statePort = 0 }
            }
        }
        catch { }
    }

    # Prefer authenticated shutdown. The extension may still have the previous token.
    $candidates = @(foreach ($cfg in $configs) {
        $cfg
        if ($stateTrusted -and $statePort -gt 0 -and $statePort -ne $cfg.Port) {
            [pscustomobject]@{ Port = $statePort; Token = $cfg.Token }
        }
    })
    $ports = @($candidates | ForEach-Object Port | Sort-Object -Unique)
    if ($stateTrusted -and $statePort -gt 0 -and $ports -notcontains $statePort) { $ports += $statePort }
    $attempted = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $confirmed = [Collections.Generic.HashSet[int]]::new()
    $unconfirmed = [Collections.Generic.HashSet[int]]::new()
    $portStates = @{}
    foreach ($port in $ports) {
        $portStates[[int]$port] = Get-BrowserReaderLoopbackPortState -Port $port
    }
    foreach ($candidate in $candidates) {
        $port = [int]$candidate.Port
        if ($portStates[$port] -eq 'Closed' -or -not $attempted.Add("$port/$($candidate.Token)")) { continue }
        # The state-derived port must also correspond to the recorded PID.
        $expectedProcessId = if ($stateTrusted -and $port -eq $statePort) { $statePid } else { 0 }
        $result = Invoke-BrowserReaderAuthenticatedShutdown -Port $port -Token $candidate.Token -ExpectedProcessId $expectedProcessId
        if ($result.Matched) {
            if ($result.Stopped) {
                [void]$confirmed.Add([int]$result.ProcessId)
                [void]$unconfirmed.Remove([int]$result.ProcessId)
                $portStates[$port] = 'Closed'
            }
            else { [void]$unconfirmed.Add([int]$result.ProcessId) }
        }
    }

    # If HTTP was unavailable, only terminate a CIM-verified exact installation script.
    $cimAvailable = $false
    $processes = @()
    try {
        $processes = @(Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction Stop)
        $cimAvailable = $true
    }
    catch { }

    if ($cimAvailable) {
        foreach ($candidateProcess in $processes) {
            $candidateId = [int]$candidateProcess.ProcessId
            if ($confirmed.Contains($candidateId)) { continue }
            if ([string]::IsNullOrWhiteSpace([string]$candidateProcess.CommandLine)) {
                # An opaque node.exe is not necessarily a bridge from this installation.
                # Only a recorded PID can block here; authenticated but unconfirmed PIDs
                # are checked separately below. Recheck exit in case the CIM snapshot is stale.
                if ($stateTrusted -and $candidateId -eq $statePid -and
                    -not (Test-BrowserReaderProcessExited -ProcessId $candidateId)) {
                    throw 'Browser Reader bridge shutdown could not be verified: CIM process command line is unavailable for the recorded PID. Close the bridge and retry.'
                }
                continue
            }
            if (Test-BrowserReaderBridgeProcessMatch -ProcessName ([string]$candidateProcess.Name) -CommandLine ([string]$candidateProcess.CommandLine) -ExpectedRoot $root) {
                Stop-BrowserReaderVerifiedProcess -CimProcess $candidateProcess
                [void]$confirmed.Add($candidateId)
                [void]$unconfirmed.Remove($candidateId)
            }
        }
    }
    else {
        # A failed CIM query is not equivalent to an empty process list. Only
        # proceed without CIM when available evidence proves the old bridge is gone.
        if ($stateExists -and
            ((-not $stateTrusted -and $confirmed.Count -eq 0) -or
             ($stateTrusted -and -not $confirmed.Contains($statePid) -and -not (Test-BrowserReaderProcessExited -ProcessId $statePid)))) {
            throw 'Browser Reader bridge shutdown could not be verified: CIM is unavailable. Close the bridge and retry.'
        }

        $previousConfig = (Test-Path -LiteralPath $configPath -PathType Leaf) -or (Test-Path -LiteralPath $extConfigPath -PathType Leaf)
        if ($confirmed.Count -eq 0 -and ($previousConfig -or $stateExists) -and
            ($ports.Count -eq 0 -or @($ports | Where-Object { $portStates[[int]$_] -ne 'Closed' }).Count -gt 0)) {
            throw 'Browser Reader bridge shutdown could not be verified: old configuration or port is unavailable. Close the bridge and retry.'
        }
    }

    foreach ($candidateId in $unconfirmed) {
        if (-not (Test-BrowserReaderProcessExited -ProcessId $candidateId)) {
            throw "Browser Reader bridge shutdown could not be verified (PID $candidateId). Close the bridge and retry."
        }
    }

    # Never discard the previous state until shutdown has been verified.
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        Remove-Item -LiteralPath $statePath -Force -ErrorAction Stop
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
