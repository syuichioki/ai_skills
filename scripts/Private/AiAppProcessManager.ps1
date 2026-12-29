Set-StrictMode -Version Latest

# デスクトップアプリ本体（Antigravity / Cursor / Codex）のみを対象とした
# シンプルな事前確認・安全終了・自動再起動ヘルパー。
# 子プロセスや CLI / MCP の独自追跡・再検出は行わず、
# ファイルロックが残った場合は既存の警告・最終チェックリストへ委ねる。

function Get-AiAppProcessPropertyValue {
    param(
        $InputObject,
        [Parameter(Mandatory)][string]$Name,
        $Default = $null
    )

    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $Default
    }
    $prop = $InputObject.PSObject.Properties[$Name]
    if ($null -ne $prop) { return $prop.Value }
    return $Default
}

function Get-AiAppProcessSnapshot {
    try {
        $processes = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop)
        return [pscustomobject]@{
            Available = $true
            Processes = $processes
            Error     = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Available = $false
            Processes = @()
            Error     = $_.Exception.Message
        }
    }
}

function Get-AncestorProcessIdSet {
    param(
        [AllowEmptyCollection()][object[]]$Processes = @(),
        [int]$StartProcessId = $PID
    )

    $parentByPid = @{}
    foreach ($proc in @($Processes)) {
        $procId = Get-AiAppProcessPropertyValue -InputObject $proc -Name 'ProcessId'
        $parentId = Get-AiAppProcessPropertyValue -InputObject $proc -Name 'ParentProcessId'
        if ($null -ne $procId -and $null -ne $parentId) {
            $parentByPid[[int]$procId] = [int]$parentId
        }
    }

    $ancestors = [Collections.Generic.HashSet[int]]::new()
    $current = [int]$StartProcessId
    while ($current -gt 0 -and $ancestors.Add($current)) {
        if (-not $parentByPid.ContainsKey($current)) { break }
        $next = [int]$parentByPid[$current]
        if ($next -le 0 -or $next -eq $current) { break }
        $current = $next
    }
    return ,$ancestors
}

function Get-CurrentProcessSessionId {
    try { return [Diagnostics.Process]::GetCurrentProcess().SessionId }
    catch { return $null }
}

function Resolve-AiDesktopAppTarget {
    param(
        [Parameter(Mandatory)]$Process,
        $CurrentSessionId = $null
    )

    $sessionId = Get-AiAppProcessPropertyValue -InputObject $Process -Name 'SessionId' -Default $null
    if ($null -ne $sessionId) {
        if ([int]$sessionId -eq 0) { return $null }
        if ($null -ne $CurrentSessionId -and [int]$sessionId -ne [int]$CurrentSessionId) { return $null }
    }

    $name = [string](Get-AiAppProcessPropertyValue -InputObject $Process -Name 'Name' -Default '')
    $exePath = [string](Get-AiAppProcessPropertyValue -InputObject $Process -Name 'ExecutablePath' -Default '')

    if ($name -ieq 'Antigravity.exe') {
        return [pscustomobject]@{ Target = 'Antigravity'; AppKey = 'antigravity.exe'; DisplayName = 'Antigravity'; IsStoreCodex = $false }
    }
    if ($name -ieq 'Antigravity IDE.exe') {
        return [pscustomobject]@{ Target = 'Antigravity'; AppKey = 'antigravity ide.exe'; DisplayName = 'Antigravity IDE'; IsStoreCodex = $false }
    }
    if ($name -ieq 'Cursor.exe') {
        return [pscustomobject]@{ Target = 'Cursor'; AppKey = 'cursor.exe'; DisplayName = 'Cursor'; IsStoreCodex = $false }
    }
    if (($name -ieq 'ChatGPT.exe' -and $exePath -match 'OpenAI\.Codex') -or
        ($name -ieq 'Codex.exe' -and $exePath -match 'WindowsApps\\OpenAI\.Codex[^\\]*\\app\\Codex\.exe$')) {
        return [pscustomobject]@{
            Target       = 'Codex'
            AppKey       = 'codex-desktop'
            DisplayName  = 'Codex'
            IsStoreCodex = ($exePath -match 'WindowsApps\\OpenAI\.Codex')
        }
    }
    return $null
}

function Get-RunningAiDesktopApps {
    param(
        [AllowEmptyCollection()][string[]]$Targets = @(),
        [int]$CurrentPid = $PID
    )

    $snapshot = Get-AiAppProcessSnapshot
    if (-not $snapshot.Available) {
        return [pscustomobject]@{
            SnapshotFailed    = $true
            Error             = $snapshot.Error
            ClosableApps      = @()
            SelfHostedTargets = @()
        }
    }

    $processes = @($snapshot.Processes)
    $ancestorPids = Get-AncestorProcessIdSet -Processes $processes -StartProcessId $CurrentPid
    $effectiveTargets = @($Targets | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($effectiveTargets.Count -eq 0) {
        $effectiveTargets = @('Antigravity', 'Cursor', 'Codex')
    }

    # Target 配下にスクリプト自身の祖先 PID が含まれる場合は、その Target 全体を自動終了対象外にする
    $selfHostedSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $appMap = [ordered]@{}

    $currentSessionId = Get-CurrentProcessSessionId
    foreach ($proc in $processes) {
        $info = Resolve-AiDesktopAppTarget -Process $proc -CurrentSessionId $currentSessionId
        if ($null -eq $info) { continue }
        if ($effectiveTargets -notcontains $info.Target) { continue }

        $procIdVal = Get-AiAppProcessPropertyValue -InputObject $proc -Name 'ProcessId'
        if ($null -eq $procIdVal) { continue }
        $procId = [int]$procIdVal

        if ($ancestorPids.Contains($procId)) {
            [void]$selfHostedSet.Add($info.Target)
        }

        $exePath = [string](Get-AiAppProcessPropertyValue -InputObject $proc -Name 'ExecutablePath' -Default '')
        $mapKey = "$($info.Target)|$($info.AppKey)"
        if (-not $appMap.Contains($mapKey)) {
            $appMap[$mapKey] = [pscustomobject]@{
                Target                = [string]$info.Target
                AppKey                = [string]$info.AppKey
                DisplayName           = [string]$info.DisplayName
                DesktopExecutablePath = $exePath
                IsStoreCodex          = [bool]$info.IsStoreCodex
                Processes             = [Collections.Generic.List[object]]::new()
            }
        }
        elseif ([string]::IsNullOrWhiteSpace([string]$appMap[$mapKey].DesktopExecutablePath) -and -not [string]::IsNullOrWhiteSpace($exePath)) {
            $appMap[$mapKey].DesktopExecutablePath = $exePath
            if ($info.IsStoreCodex) { $appMap[$mapKey].IsStoreCodex = $true }
        }

        $appMap[$mapKey].Processes.Add([pscustomobject]@{
            ProcessId      = $procId
            Name           = [string](Get-AiAppProcessPropertyValue -InputObject $proc -Name 'Name' -Default '')
            ExecutablePath = $exePath
            CreationDate   = Get-AiAppProcessPropertyValue -InputObject $proc -Name 'CreationDate' -Default $null
        })
    }

    $closableApps = [Collections.Generic.List[object]]::new()
    foreach ($entry in $appMap.Values) {
        if ($selfHostedSet.Contains($entry.Target)) { continue }
        $closableApps.Add([pscustomobject]@{
            Target                = [string]$entry.Target
            AppKey                = [string]$entry.AppKey
            DisplayName           = [string]$entry.DisplayName
            DesktopExecutablePath = [string]$entry.DesktopExecutablePath
            IsStoreCodex          = [bool]$entry.IsStoreCodex
            Processes             = @($entry.Processes)
            ProcessCount          = $entry.Processes.Count
        })
    }

    return [pscustomobject]@{
        SnapshotFailed    = $false
        Error             = $null
        ClosableApps      = $closableApps.ToArray()
        SelfHostedTargets = @($selfHostedSet)
    }
}

function Get-LiveProcessById {
    param([Parameter(Mandatory)][int]$ProcessId)

    try { return [Diagnostics.Process]::GetProcessById($ProcessId) }
    catch [ArgumentException] { return $null }
    catch [InvalidOperationException] { return $null }
}

function Test-LiveProcessExited {
    param([Parameter(Mandatory)][int]$ProcessId)

    $proc = Get-LiveProcessById -ProcessId $ProcessId
    if ($null -eq $proc) { return $true }
    try { return [bool]$proc.HasExited }
    catch { return $false }
    finally { try { $proc.Dispose() } catch { } }
}

function Stop-VerifiedAiDesktopProcess {
    param(
        [Parameter(Mandatory)]$ProcessInfo,
        [Parameter(Mandatory)][ValidateSet('Graceful', 'Force')][string]$Mode,
        [Parameter(Mandatory)]$AncestorPids
    )

    $procId = [int](Get-AiAppProcessPropertyValue -InputObject $ProcessInfo -Name 'ProcessId' -Default 0)
    $expectedName = [string](Get-AiAppProcessPropertyValue -InputObject $ProcessInfo -Name 'Name' -Default '')
    $expectedCreation = Get-AiAppProcessPropertyValue -InputObject $ProcessInfo -Name 'CreationDate' -Default $null

    if ($procId -le 0) {
        return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'IdentityMismatch'; Error = '無効な PID です。' }
    }
    if ($AncestorPids.Contains($procId)) {
        return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'SkippedAncestor'; Error = '現在のスクリプトを実行中の親プロセスのため除外しました。' }
    }

    $process = Get-LiveProcessById -ProcessId $procId
    if ($null -eq $process) {
        return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'AlreadyExited'; Error = $null }
    }

    try {
        if ($process.HasExited) {
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'AlreadyExited'; Error = $null }
        }

        $expectedBaseName = [IO.Path]::GetFileNameWithoutExtension($expectedName)
        $actualName = [string]$process.ProcessName
        if (-not [string]::IsNullOrWhiteSpace($expectedBaseName) -and -not $actualName.Equals($expectedBaseName, [StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'IdentityMismatch'; Error = "プロセス名が一致しません（期待: $expectedBaseName / 実際: $actualName）。" }
        }

        if ($expectedCreation -isnot [DateTime]) {
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'IdentityMismatch'; Error = '起動時刻を取得できないためスキップしました。' }
        }

        if ([Math]::Abs(($process.StartTime.ToUniversalTime() - $expectedCreation.ToUniversalTime()).TotalSeconds) -gt 1) {
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'IdentityMismatch'; Error = '起動時刻が一致しないため PID 再利用の可能性があります。' }
        }

        if ($Mode -eq 'Graceful') {
            if ($process.MainWindowHandle -ne [IntPtr]::Zero) {
                [void]$process.CloseMainWindow()
                return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'CloseRequested'; Error = $null }
            }
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'NoMainWindow'; Error = $null }
        }

        try { $process.Kill() }
        catch {
            if ($process.HasExited) {
                return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'AlreadyExited'; Error = $null }
            }
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'Failed'; Error = $_.Exception.Message }
        }

        if (-not $process.WaitForExit(3000)) {
            return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'Failed'; Error = '強制終了後の待機がタイムアウトしました。' }
        }
        return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'Killed'; Error = $null }
    }
    catch {
        return [pscustomobject]@{ ProcessId = $procId; Name = $expectedName; Status = 'Failed'; Error = $_.Exception.Message }
    }
    finally {
        try { $process.Dispose() } catch { }
    }
}

function Stop-AiDesktopApps {
    param(
        [AllowEmptyCollection()][object[]]$Apps = @(),
        [int]$CurrentPid = $PID,
        [int]$GracefulTimeoutMs = 5000
    )

    $closedApps = [Collections.Generic.List[object]]::new()
    $incompleteTargets = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $failedProcesses = [Collections.Generic.List[object]]::new()
    $skippedProcesses = [Collections.Generic.List[object]]::new()
    $failedPids = [Collections.Generic.HashSet[int]]::new()
    $skippedPids = [Collections.Generic.HashSet[int]]::new()

    if (@($Apps).Count -eq 0) {
        return [pscustomobject]@{
            ClosedApps        = @()
            IncompleteTargets = @()
            FailedProcesses   = @()
            SkippedProcesses  = @()
        }
    }

    $initialSnapshot = Get-AiAppProcessSnapshot
    if ($initialSnapshot.Available) {
        $initialAncestors = Get-AncestorProcessIdSet -Processes $initialSnapshot.Processes -StartProcessId $CurrentPid
    }
    else {
        $initialAncestors = [Collections.Generic.HashSet[int]]::new()
        [void]$initialAncestors.Add([int]$CurrentPid)
    }

    # 第 1 段階: デスクトップアプリ本体へ穏やかな終了を要求する
    foreach ($app in @($Apps)) {
        foreach ($proc in @($app.Processes)) {
            $res = Stop-VerifiedAiDesktopProcess -ProcessInfo $proc -Mode Graceful -AncestorPids $initialAncestors
            if ($res.Status -in @('SkippedAncestor', 'IdentityMismatch') -and $skippedPids.Add([int]$res.ProcessId)) {
                $skippedProcesses.Add([pscustomobject]@{ Target = $app.Target; ProcessId = $res.ProcessId; Name = $res.Name; Status = $res.Status; Error = $res.Error })
            }
        }
    }

    # 最大 GracefulTimeoutMs 待機して自然終了を待つ
    $deadline = [DateTime]::UtcNow.AddMilliseconds([Math]::Max(0, $GracefulTimeoutMs))
    while ([DateTime]::UtcNow -lt $deadline) {
        $stillAlive = $false
        foreach ($app in @($Apps)) {
            foreach ($proc in @($app.Processes)) {
                if (-not (Test-LiveProcessExited -ProcessId ([int]$proc.ProcessId))) {
                    $stillAlive = $true
                    break
                }
            }
            if ($stillAlive) { break }
        }
        if (-not $stillAlive) { break }
        Start-Sleep -Milliseconds 250
    }

    # 第 2 段階（案 B）: 残存している本体プロセスを再照合して自動強制終了する
    $retrySnapshot = Get-AiAppProcessSnapshot
    if ($retrySnapshot.Available) {
        $retryAncestors = Get-AncestorProcessIdSet -Processes $retrySnapshot.Processes -StartProcessId $CurrentPid
    }
    else {
        $retryAncestors = $initialAncestors
    }

    foreach ($app in @($Apps)) {
        $allExited = $true
        foreach ($proc in @($app.Processes)) {
            $procId = [int]$proc.ProcessId
            if ($skippedPids.Contains($procId)) {
                $allExited = $false
                continue
            }
            if (Test-LiveProcessExited -ProcessId $procId) { continue }

            $killRes = Stop-VerifiedAiDesktopProcess -ProcessInfo $proc -Mode Force -AncestorPids $retryAncestors
            if ($killRes.Status -eq 'Failed') {
                $allExited = $false
                [void]$failedPids.Add($procId)
                $failedProcesses.Add([pscustomobject]@{ Target = $app.Target; ProcessId = $killRes.ProcessId; Name = $killRes.Name; Status = $killRes.Status; Error = $killRes.Error })
            }
            elseif ($killRes.Status -in @('SkippedAncestor', 'IdentityMismatch')) {
                $allExited = $false
                if ($skippedPids.Add($procId)) {
                    $skippedProcesses.Add([pscustomobject]@{ Target = $app.Target; ProcessId = $killRes.ProcessId; Name = $killRes.Name; Status = $killRes.Status; Error = $killRes.Error })
                }
            }
            elseif (-not (Test-LiveProcessExited -ProcessId $procId)) {
                $allExited = $false
            }
        }

        if ($allExited) {
            $closedApps.Add([pscustomobject]@{
                Target                = [string]$app.Target
                AppKey                = [string]$app.AppKey
                DisplayName           = [string]$app.DisplayName
                DesktopExecutablePath = [string]$app.DesktopExecutablePath
                IsStoreCodex          = [bool]$app.IsStoreCodex
            })
        }
        else {
            [void]$incompleteTargets.Add([string]$app.Target)
        }
    }

    return [pscustomobject]@{
        ClosedApps        = $closedApps.ToArray()
        IncompleteTargets = @($incompleteTargets)
        FailedProcesses   = $failedProcesses.ToArray()
        SkippedProcesses  = $skippedProcesses.ToArray()
    }
}

function Get-StoreCodexAppId {
    param([AllowEmptyString()][string]$InstallLocation = '')

    if ([string]::IsNullOrWhiteSpace($InstallLocation)) {
        try {
            $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop | Select-Object -First 1
            if ($null -ne $pkg) { $InstallLocation = [string]$pkg.InstallLocation }
        }
        catch { return 'App' }
    }
    if ([string]::IsNullOrWhiteSpace($InstallLocation)) { return 'App' }

    $manifestPath = Join-Path $InstallLocation 'AppxManifest.xml'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return 'App' }

    try {
        [xml]$manifest = [IO.File]::ReadAllText($manifestPath, [Text.Encoding]::UTF8)
        $appsNode = $manifest.DocumentElement.SelectSingleNode('*[local-name()="Applications"]')
        if ($null -eq $appsNode) { return 'App' }

        $candidates = [Collections.Generic.List[object]]::new()
        foreach ($node in @($appsNode.SelectNodes('*[local-name()="Application"]'))) {
            $id = [string]$node.GetAttribute('Id')
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $veNode = $node.SelectSingleNode('*[local-name()="VisualElements"]')
            $appListEntry = if ($null -ne $veNode) { [string]$veNode.GetAttribute('AppListEntry') } else { '' }
            if ($appListEntry -ieq 'none') { continue }
            $candidates.Add([pscustomobject]@{ Id = $id; Executable = [string]$node.GetAttribute('Executable') })
        }
        if ($candidates.Count -eq 0) { return 'App' }
        $preferred = $candidates | Where-Object { $_.Executable -match 'ChatGPT\.exe|Codex\.exe' } | Select-Object -First 1
        if ($null -ne $preferred) { return [string]$preferred.Id }
        return [string]$candidates[0].Id
    }
    catch { return 'App' }
}

function Get-StoreCodexPackageFamilyName {
    try {
        $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop | Select-Object -First 1
        if ($null -ne $pkg -and -not [string]::IsNullOrWhiteSpace([string]$pkg.PackageFamilyName)) {
            return [string]$pkg.PackageFamilyName
        }
    }
    catch { }
    return $null
}

function Resolve-StorePackageFromExecutablePath {
    param([AllowEmptyString()][string]$ExecutablePath = '')

    if ([string]::IsNullOrWhiteSpace($ExecutablePath)) { return $null }
    if ($ExecutablePath -match '(?i)^(?<installLoc>.+\\WindowsApps\\(?<pkgName>[^\\]+)_\d+\.\d+\.\d+\.\d+_[^\\]+_(?<pubId>[^\\_]+))\\') {
        return [pscustomobject]@{
            PackageFamilyName = "$($Matches['pkgName'])_$($Matches['pubId'])"
            InstallLocation   = [string]$Matches['installLoc']
        }
    }
    return $null
}

function Sync-ProcessEnvironmentFromRegistry {
    # ShellExecute 起動でハンドル継承を避けつつ、退避済みの最新 Machine/User 環境変数を反映する
    try {
        $machineVars = [Environment]::GetEnvironmentVariables('Machine')
        $userVars = [Environment]::GetEnvironmentVariables('User')

        # Machine スコープの USERNAME=SYSTEM 等でログオンユーザーの値を壊さないよう除外する
        $skipKeys = @('USERNAME', 'PROCESSOR_ARCHITECTURE')
        $mergeListKeys = @('Path', 'PSModulePath')
        $mergedLists = @{}
        $seenLists = @{}
        foreach ($mk in $mergeListKeys) {
            $mergedLists[$mk] = [Collections.Generic.List[string]]::new()
            $seenLists[$mk] = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }

        foreach ($scopeVars in @($machineVars, $userVars)) {
            if ($null -eq $scopeVars) { continue }
            foreach ($entry in $scopeVars.GetEnumerator()) {
                $key = [string]$entry.Key
                if ([string]::IsNullOrWhiteSpace($key)) { continue }
                if ($skipKeys -contains $key) { continue }
                $val = [string]$entry.Value
                $matchedMergeKey = $mergeListKeys | Where-Object { $_ -ieq $key } | Select-Object -First 1
                if ($null -ne $matchedMergeKey) {
                    foreach ($part in ($val -split ';')) {
                        $trimmed = $part.Trim()
                        if (-not [string]::IsNullOrWhiteSpace($trimmed) -and $seenLists[$matchedMergeKey].Add($trimmed)) {
                            $mergedLists[$matchedMergeKey].Add($trimmed)
                        }
                    }
                    continue
                }
                [Environment]::SetEnvironmentVariable($key, $val, 'Process')
            }
        }

        foreach ($mk in $mergeListKeys) {
            if ($mergedLists[$mk].Count -gt 0) {
                [Environment]::SetEnvironmentVariable($mk, ($mergedLists[$mk] -join ';'), 'Process')
            }
        }
    }
    catch { }
}

function Initialize-DetachedProcessLauncherType {
    if ('AiSkills.DetachedProcessLauncher' -as [type]) {
        return
    }

    $source = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace AiSkills {
    public static class DetachedProcessLauncher {
        private const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
        private const uint CREATE_NO_WINDOW = 0x08000000;
        private const uint WAIT_OBJECT_0 = 0x00000000;
        private const uint WAIT_TIMEOUT = 0x00000102;

        public sealed class LaunchResult {
            public bool Created { get; set; }
            public bool TimedOut { get; set; }
            public int Win32Error { get; set; }
            public int ExitCode { get; set; }
            public int ProcessId { get; set; }
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct STARTUPINFO {
            public int cb;
            public string lpReserved;
            public string lpDesktop;
            public string lpTitle;
            public int dwX;
            public int dwY;
            public int dwXSize;
            public int dwYSize;
            public int dwXCountChars;
            public int dwYCountChars;
            public int dwFillAttribute;
            public int dwFlags;
            public short wShowWindow;
            public short cbReserved2;
            public IntPtr lpReserved2;
            public IntPtr hStdInput;
            public IntPtr hStdOutput;
            public IntPtr hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION {
            public IntPtr hProcess;
            public IntPtr hThread;
            public int dwProcessId;
            public int dwThreadId;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcessW(
            string lpApplicationName,
            StringBuilder lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref STARTUPINFO lpStartupInfo,
            out PROCESS_INFORMATION lpProcessInformation);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetExitCodeProcess(IntPtr hProcess, out uint lpExitCode);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateProcess(IntPtr hProcess, uint uExitCode);

        public static LaunchResult RunNoWindow(string applicationName, string commandLine, int timeoutMs) {
            var si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            // SW_HIDE を設定しないことで、中間ランチャーから起動される GUI アプリの通常表示を妨げない
            si.dwFlags = 0;

            PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
            var cmdBuilder = new StringBuilder(commandLine ?? string.Empty);

            // bInheritHandles = false と CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP により、
            // 親コンソールと標準ハンドルを切り離したまま同期済み環境変数を継承する
            bool created = CreateProcessW(
                applicationName,
                cmdBuilder,
                IntPtr.Zero,
                IntPtr.Zero,
                false,
                CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP,
                IntPtr.Zero,
                null,
                ref si,
                out pi);

            if (!created) {
                return new LaunchResult {
                    Created = false,
                    TimedOut = false,
                    Win32Error = Marshal.GetLastWin32Error(),
                    ExitCode = -1
                };
            }

            try {
                uint waitDuration = timeoutMs > 0 ? (uint)timeoutMs : 0u;
                uint waitResult = WaitForSingleObject(pi.hProcess, waitDuration);
                if (waitResult == WAIT_TIMEOUT) {
                    // タイムアウト後に中間ランチャーが残存して後からアプリを起動する食い違いを防ぐため、確実に停止させる
                    TerminateProcess(pi.hProcess, 1u);
                    WaitForSingleObject(pi.hProcess, 3000u);
                    return new LaunchResult {
                        Created = true,
                        TimedOut = true,
                        Win32Error = 0,
                        ExitCode = -1,
                        ProcessId = pi.dwProcessId
                    };
                }
                if (waitResult != WAIT_OBJECT_0) {
                    return new LaunchResult {
                        Created = true,
                        TimedOut = false,
                        Win32Error = Marshal.GetLastWin32Error(),
                        ExitCode = -1,
                        ProcessId = pi.dwProcessId
                    };
                }

                uint exitCode;
                if (!GetExitCodeProcess(pi.hProcess, out exitCode)) {
                    return new LaunchResult {
                        Created = true,
                        TimedOut = false,
                        Win32Error = Marshal.GetLastWin32Error(),
                        ExitCode = -1,
                        ProcessId = pi.dwProcessId
                    };
                }

                return new LaunchResult {
                    Created = true,
                    TimedOut = false,
                    Win32Error = 0,
                    ExitCode = unchecked((int)exitCode),
                    ProcessId = pi.dwProcessId
                };
            }
            finally {
                if (pi.hThread != IntPtr.Zero) { CloseHandle(pi.hThread); }
                if (pi.hProcess != IntPtr.Zero) { CloseHandle(pi.hProcess); }
            }
        }
    }
}
'@

    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
}

function Get-DetachedLauncherPowerShellPath {
    # MSIX 版 pwsh.exe の App Execution Alias を避けるため、System32 の Windows PowerShell 実バイナリを優先する
    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $windowsPowerShell -PathType Leaf) {
        return $windowsPowerShell
    }
    return [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
}

function Start-DetachedDesktopExecutable {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [int]$TimeoutMs = 10000
    )

    Initialize-DetachedProcessLauncherType
    $launcherExe = Get-DetachedLauncherPowerShellPath

    # 中間ランチャー自身は即終了させ、一時受け渡し変数はアプリ起動前に消去し、
    # powershell.exe 起動時に再構成された PSModulePath も呼び出し元の値へ戻す
    $helperScript = @'
$target = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')
$hasOrigPsMod = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', 'Process')
$origPsMod = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', 'Process')
[Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $null, 'Process')
[Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', $null, 'Process')
[Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', $null, 'Process')
if ($hasOrigPsMod -eq '1') {
    [Environment]::SetEnvironmentVariable('PSModulePath', $origPsMod, 'Process')
}
elseif ($hasOrigPsMod -eq '0') {
    [Environment]::SetEnvironmentVariable('PSModulePath', $null, 'Process')
}
if ([string]::IsNullOrWhiteSpace($target)) { exit 2 }
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $target
$workDir = [IO.Path]::GetDirectoryName($target)
if (-not [string]::IsNullOrWhiteSpace($workDir)) { $psi.WorkingDirectory = $workDir }
$psi.UseShellExecute = $false
try {
    $proc = [Diagnostics.Process]::Start($psi)
    if ($null -eq $proc) { exit 3 }
    $proc.Dispose()
    exit 0
}
catch [ComponentModel.Win32Exception] {
    # 740（昇格要求）は UAC 応答待ちでタイムアウトさせないよう親プロセス側へ返す
    exit (10000 + [Math]::Abs($_.Exception.NativeErrorCode))
}
catch {
    exit 1
}
'@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helperScript))
    # -EncodedCommand には実行ポリシーが適用されないため、PSExecutionPolicyPreference=Bypass が継承されないよう指定しない
    $commandLine = "`"$launcherExe`" -NoProfile -NonInteractive -EncodedCommand $encoded"

    $prevTargetEnv = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')
    $prevHasPsModEnv = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', 'Process')
    $prevOrigPsModEnv = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', 'Process')
    $currentPsMod = [Environment]::GetEnvironmentVariable('PSModulePath', 'Process')
    $hasCurrentPsMod = if ($null -ne $currentPsMod) { '1' } else { '0' }
    try {
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $FilePath, 'Process')
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', $hasCurrentPsMod, 'Process')
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', $currentPsMod, 'Process')
        $result = [AiSkills.DetachedProcessLauncher]::RunNoWindow($launcherExe, $commandLine, $TimeoutMs)
    }
    finally {
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $prevTargetEnv, 'Process')
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', $prevHasPsModEnv, 'Process')
        [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', $prevOrigPsModEnv, 'Process')
    }

    if (-not $result.Created) {
        $win32Msg = ([ComponentModel.Win32Exception]::new($result.Win32Error)).Message
        throw "分離起動ランチャーの開始に失敗しました（Win32 エラー $($result.Win32Error): $win32Msg）。"
    }
    if ($result.TimedOut) {
        throw "分離起動ランチャーの完了待機がタイムアウトしたため停止しました（${TimeoutMs}ms）: $FilePath"
    }
    if ($result.ExitCode -eq 10740) {
        # Win32 エラー 740（昇格要求）は UAC 応答を待つ必要があるため、シェル経由起動を親プロセスでタイムアウトなしに実行する
        $elevatedPsi = New-Object System.Diagnostics.ProcessStartInfo
        $elevatedPsi.FileName = $FilePath
        $elevatedWorkDir = [IO.Path]::GetDirectoryName($FilePath)
        if (-not [string]::IsNullOrWhiteSpace($elevatedWorkDir)) {
            $elevatedPsi.WorkingDirectory = $elevatedWorkDir
        }
        $elevatedPsi.UseShellExecute = $true
        try {
            $elevatedProc = [Diagnostics.Process]::Start($elevatedPsi)
            if ($null -eq $elevatedProc) {
                throw "昇格起動に失敗しました（プロセスハンドルを取得できませんでした）: $FilePath"
            }
            $elevatedProc.Dispose()
            return
        }
        catch [ComponentModel.Win32Exception] {
            throw "昇格起動に失敗しました（Win32 エラー $($_.Exception.NativeErrorCode): $($_.Exception.Message)）: $FilePath"
        }
    }
    if ($result.ExitCode -ne 0) {
        if ($result.ExitCode -ge 10000) {
            $win32Code = $result.ExitCode - 10000
            $win32Msg = ([ComponentModel.Win32Exception]::new($win32Code)).Message
            throw "分離起動に失敗しました（Win32 エラー ${win32Code}: $win32Msg）: $FilePath"
        }
        if ($result.ExitCode -eq -1 -and $result.Win32Error -ne 0) {
            $win32Msg = ([ComponentModel.Win32Exception]::new($result.Win32Error)).Message
            throw "分離起動ランチャーの監視に失敗しました（Win32 エラー $($result.Win32Error): $win32Msg）: $FilePath"
        }
        throw "分離起動ランチャーが異常終了しました（終了コード $($result.ExitCode)）: $FilePath"
    }
}

function Start-AiAppDesktopProcess {
    param([Parameter(Mandatory)]$AppInfo)

    $exePath = [string](Get-AiAppProcessPropertyValue -InputObject $AppInfo -Name 'DesktopExecutablePath' -Default '')
    $isStoreCodex = [bool](Get-AiAppProcessPropertyValue -InputObject $AppInfo -Name 'IsStoreCodex' -Default $false)
    if ($isStoreCodex) {
        $pfn = $null
        $installLocation = ''
        $resolved = Resolve-StorePackageFromExecutablePath -ExecutablePath $exePath
        if ($null -ne $resolved) {
            $pfn = [string]$resolved.PackageFamilyName
            $installLocation = [string]$resolved.InstallLocation
        }
        else {
            $pfn = Get-StoreCodexPackageFamilyName
        }
        if ([string]::IsNullOrWhiteSpace($pfn)) {
            throw 'Store 版 Codex の PackageFamilyName を取得できませんでした。'
        }
        $appId = Get-StoreCodexAppId -InstallLocation $installLocation
        if ([string]::IsNullOrWhiteSpace($appId)) { $appId = 'App' }
        Start-Process -FilePath 'explorer.exe' -ArgumentList "shell:AppsFolder\$pfn!$appId" -ErrorAction Stop | Out-Null
        return
    }

    if ([string]::IsNullOrWhiteSpace($exePath) -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        throw "起動用実行ファイルが見つかりません: $exePath"
    }
    Sync-ProcessEnvironmentFromRegistry
    Start-DetachedDesktopExecutable -FilePath $exePath
}

function Restart-ClosedAiApps {
    param(
        [AllowEmptyCollection()][object[]]$ClosedDesktopApps = @(),
        [AllowEmptyCollection()][string[]]$IncompleteTargets = @(),
        $Notices = $null
    )

    if (@($ClosedDesktopApps).Count -eq 0) { return @() }

    $currentSessionId = Get-CurrentProcessSessionId
    $runningKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $snapshot = Get-AiAppProcessSnapshot
    if ($snapshot.Available) {
        foreach ($proc in @($snapshot.Processes)) {
            $info = Resolve-AiDesktopAppTarget -Process $proc -CurrentSessionId $currentSessionId
            if ($null -ne $info) {
                [void]$runningKeys.Add("$($info.Target)|$($info.AppKey)")
            }
        }
    }

    $incompleteSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($it in @($IncompleteTargets)) {
        if (-not [string]::IsNullOrWhiteSpace($it)) { [void]$incompleteSet.Add([string]$it) }
    }

    $seenKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $startedLabels = [Collections.Generic.List[string]]::new()
    $targetAllSucceeded = [ordered]@{}

    foreach ($app in @($ClosedDesktopApps)) {
        $target = [string](Get-AiAppProcessPropertyValue -InputObject $app -Name 'Target' -Default '')
        $appKey = [string](Get-AiAppProcessPropertyValue -InputObject $app -Name 'AppKey' -Default '')
        $label = [string](Get-AiAppProcessPropertyValue -InputObject $app -Name 'DisplayName' -Default $target)
        if ([string]::IsNullOrWhiteSpace($target)) { continue }
        if ([string]::IsNullOrWhiteSpace($appKey)) {
            $exePath = [string](Get-AiAppProcessPropertyValue -InputObject $app -Name 'DesktopExecutablePath' -Default '')
            $appKey = if ([bool](Get-AiAppProcessPropertyValue -InputObject $app -Name 'IsStoreCodex' -Default $false)) { 'codex-desktop' } else { [IO.Path]::GetFileName($exePath).ToLowerInvariant() }
        }
        $compositeKey = "$target|$appKey"
        if (-not $seenKeys.Add($compositeKey)) { continue }

        if (-not $targetAllSucceeded.Contains($target)) {
            $targetAllSucceeded[$target] = (-not $incompleteSet.Contains($target))
        }

        if ($runningKeys.Contains($compositeKey)) {
            $targetAllSucceeded[$target] = $false
            Write-Host ("{0} は既に起動しているため、再起動をスキップしました（変更反映のため手動で再起動してください）。" -f $label) -ForegroundColor Cyan
            continue
        }

        try {
            Start-AiAppDesktopProcess -AppInfo $app
            $startedLabels.Add($label)
        }
        catch {
            $targetAllSucceeded[$target] = $false
            $msg = "${label} の自動再起動に失敗しました。手動で再起動してください（$($_.Exception.Message)）"
            Write-Host $msg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($msg) }
        }
    }

    if ($startedLabels.Count -gt 0) {
        Write-Host ("終了した AI アプリを再起動しました: {0}" -f ($startedLabels -join ' / ')) -ForegroundColor Green
    }

    return @($targetAllSucceeded.Keys | Where-Object { [bool]$targetAllSucceeded[$_] })
}

function New-AiAppShutdownResult {
    param(
        [string]$Action = 'Continue',
        [AllowEmptyCollection()][object[]]$ClosedDesktopApps = @(),
        [AllowEmptyCollection()][string[]]$IncompleteTargets = @(),
        [AllowEmptyCollection()][object[]]$FailedProcesses = @(),
        [AllowEmptyCollection()][object[]]$SkippedProcesses = @()
    )

    return [pscustomobject]@{
        Action            = $Action
        ClosedDesktopApps = @($ClosedDesktopApps)
        IncompleteTargets = @($IncompleteTargets)
        FailedProcesses   = @($FailedProcesses)
        SkippedProcesses  = @($SkippedProcesses)
    }
}

function Test-AiAppInputRedirected {
    try { return [Console]::IsInputRedirected }
    catch { return $false }
}

function Invoke-AiAppShutdownPrompt {
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$Targets = @(),
        [Parameter(Mandatory)][string]$DestinationRoot,
        [switch]$NonInteractive,
        [switch]$CloseRunningApps,
        [switch]$SkipCloseApps,
        [switch]$WhatIf,
        $Notices = $null,
        [int]$CurrentPid = $PID
    )

    if ($SkipCloseApps -or -not (Test-IsRealUserProfileRoot -DestinationRoot $DestinationRoot)) {
        return New-AiAppShutdownResult -Action 'Continue'
    }

    $detected = Get-RunningAiDesktopApps -Targets $Targets -CurrentPid $CurrentPid
    if ($detected.SnapshotFailed) {
        $msg = "起動中の AI アプリを確認できませんでした（Win32_Process 取得失敗）。終了処理をスキップして続行します: $($detected.Error)"
        Write-Host $msg -ForegroundColor Yellow
        if ($null -ne $Notices) { $Notices.Add($msg) }
        return New-AiAppShutdownResult -Action 'Continue'
    }

    foreach ($selfTarget in @($detected.SelfHostedTargets)) {
        $selfMsg = "注意: $selfTarget は現在のスクリプトを実行中の親アプリのため自動終了できません。"
        Write-Host $selfMsg -ForegroundColor Yellow
        if ($null -ne $Notices) { $Notices.Add($selfMsg) }
    }

    $closable = @($detected.ClosableApps)
    if ($closable.Count -eq 0) {
        return New-AiAppShutdownResult -Action 'Continue'
    }

    if ($WhatIf) {
        Write-Host 'WhatIf: 以下の起動中 AI アプリ（デスクトップ本体）が終了確認の対象になります（プロセスは終了しません）:' -ForegroundColor Cyan
        foreach ($app in $closable) {
            Write-Host ("  - {0}（{1} プロセス・完了後に自動再起動）" -f $app.DisplayName, $app.ProcessCount) -ForegroundColor Cyan
        }
        return New-AiAppShutdownResult -Action 'Continue'
    }

    $isInputRedirected = Test-AiAppInputRedirected
    if ($NonInteractive -or $isInputRedirected) {
        if (-not $CloseRunningApps) {
            $names = (@($closable | ForEach-Object { $_.DisplayName }) -join ' / ')
            $msg = "起動中の AI アプリが検出されましたが、非対話モードのため終了せずに続行します（自動終了するには -CloseRunningApps を指定してください）: $names"
            Write-Host $msg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($msg) }
            return New-AiAppShutdownResult -Action 'Continue'
        }

        Write-Host '起動中の AI アプリを終了しています...' -ForegroundColor Cyan
        $autoStop = Stop-AiDesktopApps -Apps $closable -CurrentPid $CurrentPid
        foreach ($sp in @($autoStop.SkippedProcesses)) {
            $sMsg = "安全確認のためプロセス終了をスキップしました: $($sp.Name) (PID: $($sp.ProcessId)) - $($sp.Error)"
            Write-Host $sMsg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($sMsg) }
        }
        foreach ($fp in @($autoStop.FailedProcesses)) {
            $fMsg = "プロセスを終了できませんでした: $($fp.Name) (PID: $($fp.ProcessId)) - $($fp.Error)"
            Write-Host $fMsg -ForegroundColor Yellow
            if ($null -ne $Notices) { $Notices.Add($fMsg) }
        }
        return New-AiAppShutdownResult -Action 'Continue' -ClosedDesktopApps $autoStop.ClosedApps -IncompleteTargets $autoStop.IncompleteTargets -FailedProcesses $autoStop.FailedProcesses -SkippedProcesses $autoStop.SkippedProcesses
    }

    Write-Host ''
    Write-Host '起動中の AI アプリ（デスクトップ本体）が検出されました:' -ForegroundColor Yellow
    foreach ($app in $closable) {
        Write-Host ("  - {0}（{1} プロセス・完了後に自動再起動）" -f $app.DisplayName, $app.ProcessCount) -ForegroundColor Yellow
    }

    $reply = ([string](Read-Host '起動中の AI アプリを終了してから続行しますか？ [Y: 終了して続行（完了後に自動再起動） / S: 終了せず続行 / C: 中止（既定: C）]')).Trim()
    switch -Regex ($reply) {
        '^(?i)(y|yes)$' {
            Write-Host '起動中の AI アプリを終了しています...' -ForegroundColor Cyan
            $stopRes = Stop-AiDesktopApps -Apps $closable -CurrentPid $CurrentPid
            if (@($stopRes.SkippedProcesses).Count -gt 0) {
                Write-Host '安全確認のため一部プロセスの終了をスキップしました:' -ForegroundColor Yellow
                foreach ($sp in @($stopRes.SkippedProcesses)) {
                    $sMsg = "安全確認のためプロセス終了をスキップしました: $($sp.Name) (PID: $($sp.ProcessId)) - $($sp.Error)"
                    Write-Host ("  - {0} (PID: {1}): {2}" -f $sp.Name, $sp.ProcessId, $sp.Error) -ForegroundColor Yellow
                    if ($null -ne $Notices) { $Notices.Add($sMsg) }
                }
            }
            if (@($stopRes.FailedProcesses).Count -gt 0) {
                Write-Host '一部のプロセスを終了できませんでした:' -ForegroundColor Yellow
                foreach ($fp in @($stopRes.FailedProcesses)) {
                    Write-Host ("  - {0} (PID: {1}): {2}" -f $fp.Name, $fp.ProcessId, $fp.Error) -ForegroundColor Yellow
                }
                $continueReply = ([string](Read-Host '一部のプロセスを終了できませんでした。このまま続行しますか？ [y/N]')).Trim()
                if ($continueReply -notmatch '^(?i)(y|yes)$') {
                    Write-Host '処理を中止しました。' -ForegroundColor Yellow
                    if (@($stopRes.ClosedApps).Count -gt 0) {
                        [void](Restart-ClosedAiApps -ClosedDesktopApps $stopRes.ClosedApps -IncompleteTargets $stopRes.IncompleteTargets -Notices $Notices)
                    }
                    return New-AiAppShutdownResult -Action 'Canceled' -IncompleteTargets $stopRes.IncompleteTargets -FailedProcesses $stopRes.FailedProcesses -SkippedProcesses $stopRes.SkippedProcesses
                }
                foreach ($fp in @($stopRes.FailedProcesses)) {
                    if ($null -ne $Notices) {
                        $Notices.Add("終了できなかったプロセス: $($fp.Name) (PID: $($fp.ProcessId)) - $($fp.Error)")
                    }
                }
            }
            return New-AiAppShutdownResult -Action 'Continue' -ClosedDesktopApps $stopRes.ClosedApps -IncompleteTargets $stopRes.IncompleteTargets -FailedProcesses $stopRes.FailedProcesses -SkippedProcesses $stopRes.SkippedProcesses
        }
        '^(?i)(s|skip)$' {
            Write-Host '起動中の AI アプリを終了せずに続行します。' -ForegroundColor Yellow
            return New-AiAppShutdownResult -Action 'Continue'
        }
        default {
            Write-Host '処理を中止しました。' -ForegroundColor Yellow
            return New-AiAppShutdownResult -Action 'Canceled'
        }
    }
}
