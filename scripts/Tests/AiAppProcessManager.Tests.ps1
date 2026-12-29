$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Start-DetachedDesktopExecutable' {
    It 'launches a GUI executable detached from the parent console, preserves synced env vars, and clears the internal target variable' {
        $cscPath = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
        if (-not (Test-Path -LiteralPath $cscPath -PathType Leaf)) {
            return
        }

        if (-not ('AiSkillsTestConsoleProbe' -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class AiSkillsTestConsoleProbe { [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); }'
        }
        $parentConsoleHwnd = [AiSkillsTestConsoleProbe]::GetConsoleWindow().ToInt64()

        $appDir = Join-Path $TestDrive 'App & Test Dir'
        New-Item -ItemType Directory -Force -Path $appDir | Out-Null
        $csPath = Join-Path $appDir 'DummyGui.cs'
        $exePath = Join-Path $appDir 'DummyGui.exe'
        $outPath = Join-Path $TestDrive 'dummy-gui-result.txt'

        $dummySource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

internal static class DummyGui {
    private const uint TH32CS_SNAPPROCESS = 0x00000002;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PROCESSENTRY32W {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string szExeFile;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32FirstW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32NextW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AttachConsole(int dwProcessId);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetConsoleWindow();

    private static uint GetParentProcessId(uint currentPid) {
        IntPtr snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (snapshot == new IntPtr(-1)) { return 0; }
        try {
            var entry = new PROCESSENTRY32W();
            entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
            if (Process32FirstW(snapshot, ref entry)) {
                do {
                    if (entry.th32ProcessID == currentPid) {
                        return entry.th32ParentProcessID;
                    }
                } while (Process32NextW(snapshot, ref entry));
            }
            return 0;
        }
        finally {
            CloseHandle(snapshot);
        }
    }

    [STAThread]
    private static void Main() {
        string outFile = Environment.GetEnvironmentVariable("AI_SKILLS_DUMMY_OUT");
        if (string.IsNullOrEmpty(outFile)) { return; }

        uint pid = (uint)Process.GetCurrentProcess().Id;
        uint ppid = GetParentProcessId(pid);
        AttachConsole(-1);
        long consoleHwnd = GetConsoleWindow().ToInt64();
        string testEnv = Environment.GetEnvironmentVariable("AI_SKILLS_DUMMY_TEST_ENV") ?? string.Empty;
        string psModEnv = Environment.GetEnvironmentVariable("PSModulePath") ?? string.Empty;
        string execPolEnv = Environment.GetEnvironmentVariable("PSExecutionPolicyPreference") ?? string.Empty;
        string internalEnv = Environment.GetEnvironmentVariable("AI_SKILLS_DETACHED_LAUNCH_TARGET") ?? string.Empty;
        string internalModEnv = Environment.GetEnvironmentVariable("AI_SKILLS_DETACHED_ORIG_PSMODULEPATH") ?? string.Empty;
        string internalHasModEnv = Environment.GetEnvironmentVariable("AI_SKILLS_DETACHED_HAS_PSMODULEPATH") ?? string.Empty;

        string content = string.Join("\n", new[] {
            "PPID=" + ppid,
            "CONSOLE_HWND=" + consoleHwnd,
            "TEST_ENV=" + testEnv,
            "PS_MODULE_PATH=" + psModEnv,
            "EXEC_POLICY_ENV=" + execPolEnv,
            "INTERNAL_TARGET_ENV=" + internalEnv,
            "INTERNAL_MOD_ENV=" + internalModEnv,
            "INTERNAL_HAS_MOD_ENV=" + internalHasModEnv
        });
        File.WriteAllText(outFile, content, new UTF8Encoding(false));
    }
}
'@
        [IO.File]::WriteAllText($csPath, $dummySource, [Text.UTF8Encoding]::new($false))
        & $cscPath /nologo /target:winexe "/out:$exePath" $csPath | Out-Null
        $LASTEXITCODE | Should Be 0
        (Test-Path -LiteralPath $exePath -PathType Leaf) | Should Be $true

        $prevOut = [Environment]::GetEnvironmentVariable('AI_SKILLS_DUMMY_OUT', 'Process')
        $prevTestEnv = [Environment]::GetEnvironmentVariable('AI_SKILLS_DUMMY_TEST_ENV', 'Process')
        $prevPsMod = [Environment]::GetEnvironmentVariable('PSModulePath', 'Process')
        $prevExecPol = [Environment]::GetEnvironmentVariable('PSExecutionPolicyPreference', 'Process')
        $prevInternal = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')
        $prevOrigMod = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', 'Process')
        $prevHasMod = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', 'Process')
        $customPsMod = "C:\Custom\AiSkillsModules;$prevPsMod"
        try {
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DUMMY_OUT', $outPath, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DUMMY_TEST_ENV', 'expected-env-value', 'Process')
            [Environment]::SetEnvironmentVariable('PSModulePath', $customPsMod, 'Process')
            [Environment]::SetEnvironmentVariable('PSExecutionPolicyPreference', $null, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $null, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', $null, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', $null, 'Process')

            Start-DetachedDesktopExecutable -FilePath $exePath

            # 親プロセス側の一時環境変数が直後に復元されていること
            [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')) | Should Be $true
            [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', 'Process')) | Should Be $true
            [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', 'Process')) | Should Be $true

            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            while ([DateTime]::UtcNow -lt $deadline -and -not (Test-Path -LiteralPath $outPath -PathType Leaf)) {
                Start-Sleep -Milliseconds 100
            }
            (Test-Path -LiteralPath $outPath -PathType Leaf) | Should Be $true

            $kv = @{}
            foreach ($line in (Get-Content -LiteralPath $outPath -Encoding UTF8)) {
                $idx = $line.IndexOf('=')
                if ($idx -gt 0) {
                    $kv[$line.Substring(0, $idx)] = $line.Substring($idx + 1)
                }
            }
            [int]$kv['PPID'] | Should Not Be 0
            [int]$kv['PPID'] | Should Not Be $PID
            if ($parentConsoleHwnd -ne 0) {
                [long]$kv['CONSOLE_HWND'] | Should Not Be $parentConsoleHwnd
            }
            $kv['TEST_ENV'] | Should Be 'expected-env-value'
            $kv['PS_MODULE_PATH'] | Should Be $customPsMod
            $kv['EXEC_POLICY_ENV'] | Should Be ''
            $kv['INTERNAL_TARGET_ENV'] | Should Be ''
            $kv['INTERNAL_MOD_ENV'] | Should Be ''
            $kv['INTERNAL_HAS_MOD_ENV'] | Should Be ''
        }
        finally {
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DUMMY_OUT', $prevOut, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DUMMY_TEST_ENV', $prevTestEnv, 'Process')
            [Environment]::SetEnvironmentVariable('PSModulePath', $prevPsMod, 'Process')
            [Environment]::SetEnvironmentVariable('PSExecutionPolicyPreference', $prevExecPol, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $prevInternal, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_ORIG_PSMODULEPATH', $prevOrigMod, 'Process')
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_HAS_PSMODULEPATH', $prevHasMod, 'Process')
        }
    }

    It 'terminates the launcher process when RunNoWindow times out' {
        Initialize-DetachedProcessLauncherType
        $launcherExe = Get-DetachedLauncherPowerShellPath
        $cmdLine = "`"$launcherExe`" -NoProfile -NonInteractive -Command `"Start-Sleep -Seconds 30`""
        $res = [AiSkills.DetachedProcessLauncher]::RunNoWindow($launcherExe, $cmdLine, 200)
        $res.Created | Should Be $true
        $res.TimedOut | Should Be $true
        ($res.ProcessId -gt 0) | Should Be $true

        $stillAlive = $false
        try {
            $proc = [Diagnostics.Process]::GetProcessById($res.ProcessId)
            try { $stillAlive = -not $proc.HasExited }
            finally { $proc.Dispose() }
        }
        catch [ArgumentException] {
            $stillAlive = $false
        }
        $stillAlive | Should Be $false
    }

    It 'throws and restores the internal target variable when given an invalid zero-byte executable' {
        $invalidExe = Join-Path $TestDrive 'invalid-empty.exe'
        [IO.File]::WriteAllBytes($invalidExe, [byte[]]@())

        $prevInternal = [Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')
        try {
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'restore-me', 'Process')
            $threw = $false
            $errMessage = ''
            try {
                Start-DetachedDesktopExecutable -FilePath $invalidExe
            }
            catch {
                $threw = $true
                $errMessage = $_.Exception.Message
            }
            $threw | Should Be $true
            $errMessage | Should Match 'Win32 エラー 193|分離起動に失敗しました'
            ([Environment]::GetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', 'Process')) | Should Be 'restore-me'
        }
        finally {
            [Environment]::SetEnvironmentVariable('AI_SKILLS_DETACHED_LAUNCH_TARGET', $prevInternal, 'Process')
        }
    }
}

Describe 'AiAppProcessManager (desktop apps only)' {
    It 'classifies Antigravity, Antigravity IDE, Cursor, and Store Codex desktop apps while ignoring CLI, MCP, services, and unrelated ChatGPT' {
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Antigravity.exe'; ExecutablePath = 'E:\Apps\Antigravity\Antigravity.exe'; SessionId = 1 })).Target | Should Be 'Antigravity'
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Antigravity IDE.exe'; ExecutablePath = 'D:\Apps\Antigravity IDE\Antigravity IDE.exe'; SessionId = 1 })).DisplayName | Should Be 'Antigravity IDE'
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Cursor.exe'; ExecutablePath = 'D:\Custom\Cursor\Cursor.exe'; SessionId = 1 })).Target | Should Be 'Cursor'

        $storeChatGpt = Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'ChatGPT.exe'; ExecutablePath = 'D:\WindowsApps\OpenAI.Codex_99.0.0.0_x64__dummy\app\ChatGPT.exe'; SessionId = 1 })
        $storeChatGpt.Target | Should Be 'Codex'
        $storeChatGpt.IsStoreCodex | Should Be $true

        $storeCodex = Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Codex.exe'; ExecutablePath = 'D:\WindowsApps\OpenAI.Codex_1.0.0.0_x64__dummy\app\Codex.exe'; SessionId = 1 })
        $storeCodex.Target | Should Be 'Codex'
        $storeCodex.IsStoreCodex | Should Be $true

        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'ChatGPT.exe'; ExecutablePath = 'C:\Program Files\OpenAI.ChatGPT\ChatGPT.exe'; SessionId = 1 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'codex.exe'; ExecutablePath = 'D:\WindowsApps\OpenAI.Codex_1.0.0.0_x64__dummy\app\resources\codex.exe'; SessionId = 1 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Cursor.exe'; ExecutablePath = 'C:\Cursor\Cursor.exe'; SessionId = 0 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Cursor.exe'; ExecutablePath = 'C:\Cursor\Cursor.exe'; SessionId = 2 }) -CurrentSessionId 1) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'Cursor.exe'; ExecutablePath = 'C:\Cursor\Cursor.exe'; SessionId = 1 }) -CurrentSessionId 1).Target | Should Be 'Cursor'
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'codex-windows-sandbox-service.exe'; ExecutablePath = 'C:\svc\codex-windows-sandbox-service.exe'; SessionId = 0 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'node.exe'; ExecutablePath = 'C:\node\node.exe'; SessionId = 1 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'serena.exe'; ExecutablePath = 'C:\uv\serena.exe'; SessionId = 1 })) | Should Be $null
        (Resolve-AiDesktopAppTarget -Process ([pscustomobject]@{ Name = 'agent-host.exe'; ExecutablePath = 'C:\Users\u\.grok\bin\agent-host.exe'; SessionId = 1 })) | Should Be $null
    }

    It 'merges duplicate desktop processes even when empty ExecutablePath comes first or last, and excludes self ancestor target' {
        $now = [DateTime]::UtcNow
        $currentSessionId = Get-CurrentProcessSessionId
        Mock -CommandName Get-AiAppProcessSnapshot -MockWith {
            return [pscustomobject]@{
                Available = $true
                Error     = $null
                Processes = @(
                    [pscustomobject]@{ ProcessId = 100; ParentProcessId = 1; Name = 'Cursor.exe'; ExecutablePath = ''; CreationDate = $now; SessionId = $currentSessionId },
                    [pscustomobject]@{ ProcessId = 101; ParentProcessId = 100; Name = 'Cursor.exe'; ExecutablePath = 'D:\Custom\Cursor\Cursor.exe'; CreationDate = $now; SessionId = $currentSessionId },
                    [pscustomobject]@{ ProcessId = 102; ParentProcessId = 100; Name = 'Cursor.exe'; ExecutablePath = ''; CreationDate = $now; SessionId = $currentSessionId },
                    [pscustomobject]@{ ProcessId = 103; ParentProcessId = 1; Name = 'Cursor.exe'; ExecutablePath = 'D:\OtherSession\Cursor.exe'; CreationDate = $now; SessionId = ($currentSessionId + 1) },
                    [pscustomobject]@{ ProcessId = 200; ParentProcessId = 1; Name = 'Antigravity.exe'; ExecutablePath = 'C:\AG\Antigravity.exe'; CreationDate = $now; SessionId = $currentSessionId },
                    [pscustomobject]@{ ProcessId = 201; ParentProcessId = 200; Name = 'powershell.exe'; ExecutablePath = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'; CreationDate = $now; SessionId = $currentSessionId }
                )
            }
        }

        $detected = Get-RunningAiDesktopApps -Targets @('Cursor', 'Antigravity') -CurrentPid 201
        @($detected.SelfHostedTargets) | Should Be 'Antigravity'
        @($detected.ClosableApps).Count | Should Be 1
        $detected.ClosableApps[0].Target | Should Be 'Cursor'
        $detected.ClosableApps[0].DesktopExecutablePath | Should Be 'D:\Custom\Cursor\Cursor.exe'
        $detected.ClosableApps[0].ProcessCount | Should Be 3
    }

    It 'skips termination on ancestor PID or PID reuse' {
        $now = [DateTime]::UtcNow
        $ancestors = [Collections.Generic.HashSet[int]]::new()
        [void]$ancestors.Add(555)

        (Stop-VerifiedAiDesktopProcess -ProcessInfo ([pscustomobject]@{ ProcessId = 555; Name = 'Cursor.exe'; CreationDate = $now }) -Mode Force -AncestorPids $ancestors).Status | Should Be 'SkippedAncestor'

        $selfProc = [Diagnostics.Process]::GetCurrentProcess()
        (Stop-VerifiedAiDesktopProcess -ProcessInfo ([pscustomobject]@{ ProcessId = $selfProc.Id; Name = 'Cursor.exe'; CreationDate = $selfProc.StartTime }) -Mode Force -AncestorPids ([Collections.Generic.HashSet[int]]::new())).Status | Should Be 'IdentityMismatch'
        (Stop-VerifiedAiDesktopProcess -ProcessInfo ([pscustomobject]@{ ProcessId = $selfProc.Id; Name = ($selfProc.ProcessName + '.exe'); CreationDate = $selfProc.StartTime.AddHours(-1) }) -Mode Force -AncestorPids ([Collections.Generic.HashSet[int]]::new())).Status | Should Be 'IdentityMismatch'
    }

    Context 'Stop-AiDesktopApps' {
        It 'gracefully closes then force-kills remaining processes, and tracks IncompleteTargets accurately' {
            $now = [DateTime]::UtcNow
            $apps = @(
                [pscustomobject]@{
                    Target = 'Cursor'; AppKey = 'cursor.exe'; DisplayName = 'Cursor'; DesktopExecutablePath = 'C:\Cursor\Cursor.exe'; IsStoreCodex = $false
                    Processes = @([pscustomobject]@{ ProcessId = 2000; Name = 'Cursor.exe'; CreationDate = $now })
                },
                [pscustomobject]@{
                    Target = 'Antigravity'; AppKey = 'antigravity.exe'; DisplayName = 'Antigravity'; DesktopExecutablePath = 'C:\AG\Antigravity.exe'; IsStoreCodex = $false
                    Processes = @([pscustomobject]@{ ProcessId = 3000; Name = 'Antigravity.exe'; CreationDate = $now })
                },
                [pscustomobject]@{
                    Target = 'Antigravity'; AppKey = 'antigravity ide.exe'; DisplayName = 'Antigravity IDE'; DesktopExecutablePath = 'D:\AG\Antigravity IDE.exe'; IsStoreCodex = $false
                    Processes = @([pscustomobject]@{ ProcessId = 3001; Name = 'Antigravity IDE.exe'; CreationDate = $now })
                }
            )
            Mock -CommandName Get-AiAppProcessSnapshot -MockWith { return [pscustomobject]@{ Available = $true; Error = $null; Processes = @() } }

            $script:killed = [Collections.Generic.HashSet[int]]::new()
            Mock -CommandName Test-LiveProcessExited -MockWith {
                if ($ProcessId -eq 2000) { return $script:killed.Contains(2000) }
                if ($ProcessId -eq 3000) { return $script:killed.Contains(3000) }
                return $false
            }
            Mock -CommandName Stop-VerifiedAiDesktopProcess -MockWith {
                $pidVal = [int]$ProcessInfo.ProcessId
                if ($pidVal -eq 3001) { return [pscustomobject]@{ ProcessId = 3001; Name = 'Antigravity IDE.exe'; Status = 'IdentityMismatch'; Error = '起動時刻不一致' } }
                if ($Mode -eq 'Force') {
                    [void]$script:killed.Add($pidVal)
                    return [pscustomobject]@{ ProcessId = $pidVal; Name = $ProcessInfo.Name; Status = 'Killed'; Error = $null }
                }
                return [pscustomobject]@{ ProcessId = $pidVal; Name = $ProcessInfo.Name; Status = 'CloseRequested'; Error = $null }
            }

            $res = Stop-AiDesktopApps -Apps $apps -CurrentPid 9999 -GracefulTimeoutMs 0
            (@($res.ClosedApps | ForEach-Object { $_.DisplayName }) -join ',') | Should Be 'Cursor,Antigravity'
            (@($res.IncompleteTargets) -join ',') | Should Be 'Antigravity'
            @($res.SkippedProcesses | Where-Object { $_.ProcessId -eq 3001 }).Count | Should Be 1
        }
    }

    Context 'Invoke-AiAppShutdownPrompt' {
        It 'handles C / S / Y, CIM failure, WhatIf, NonInteractive, and non-profile safely' {
            Mock -CommandName Test-IsRealUserProfileRoot -MockWith { $true }
            Mock -CommandName Get-AiAppProcessSnapshot -MockWith { return [pscustomobject]@{ Available = $false; Processes = @(); Error = 'CIM unavailable' } }
            $notices = [Collections.Generic.List[string]]::new()
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -Notices $notices -CurrentPid 9999).Action | Should Be 'Continue'
            ($notices -join "`n") | Should Match '確認できませんでした'

            $now = [DateTime]::UtcNow
            $curSid = Get-CurrentProcessSessionId
            Mock -CommandName Get-AiAppProcessSnapshot -MockWith {
                return [pscustomobject]@{
                    Available = $true; Error = $null
                    Processes = @([pscustomobject]@{ ProcessId = 2000; ParentProcessId = 1; Name = 'Cursor.exe'; ExecutablePath = 'C:\Cursor\Cursor.exe'; CreationDate = $now; SessionId = $curSid })
                }
            }
            $script:stopCalls = 0
            Mock -CommandName Stop-AiDesktopApps -MockWith {
                $script:stopCalls++
                return [pscustomobject]@{
                    ClosedApps = @([pscustomobject]@{ Target = 'Cursor'; AppKey = 'cursor.exe'; DisplayName = 'Cursor'; DesktopExecutablePath = 'C:\Cursor\Cursor.exe'; IsStoreCodex = $false })
                    IncompleteTargets = @(); FailedProcesses = @(); SkippedProcesses = @()
                }
            }
            Mock -CommandName Test-AiAppInputRedirected -MockWith { $false }

            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -WhatIf -CurrentPid 9999).Action | Should Be 'Continue'
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -NonInteractive -CurrentPid 9999).Action | Should Be 'Continue'
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -SkipCloseApps -CurrentPid 9999).Action | Should Be 'Continue'
            $script:stopCalls | Should Be 0

            Mock -CommandName Read-Host -MockWith { 'C' }
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -CurrentPid 9999).Action | Should Be 'Canceled'
            Mock -CommandName Read-Host -MockWith { 'S' }
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -CurrentPid 9999).Action | Should Be 'Continue'
            $script:stopCalls | Should Be 0

            Mock -CommandName Read-Host -MockWith { 'Y' }
            $yRes = Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot 'C:\Users\fake' -CurrentPid 9999
            $yRes.Action | Should Be 'Continue'
            @($yRes.ClosedDesktopApps).Count | Should Be 1
            $script:stopCalls | Should Be 1

            Mock -CommandName Test-IsRealUserProfileRoot -MockWith { $false }
            (Invoke-AiAppShutdownPrompt -Targets @('Cursor') -DestinationRoot $TestDrive -CurrentPid 9999).Action | Should Be 'Continue'
            $script:stopCalls | Should Be 1
        }
    }

    Context 'Restart-ClosedAiApps and Store Codex AppId' {
        It 'restarts closed apps independently, respects IncompleteTargets, and uses explorer AppsFolder for Store Codex' {
            $curSid = Get-CurrentProcessSessionId
            Mock -CommandName Get-AiAppProcessSnapshot -MockWith {
                return [pscustomobject]@{
                    Available = $true; Error = $null
                    Processes = @([pscustomobject]@{ ProcessId = 100; Name = 'Antigravity.exe'; ExecutablePath = 'C:\AG\Antigravity.exe'; SessionId = $curSid })
                }
            }
            Mock -CommandName Get-StoreCodexPackageFamilyName -MockWith { 'OpenAI.Codex_dummy' }
            Mock -CommandName Get-StoreCodexAppId -MockWith { 'App' }
            Mock -CommandName Test-Path -MockWith { $true }
            Mock -CommandName Sync-ProcessEnvironmentFromRegistry -MockWith { }

            $script:started = [Collections.Generic.List[string]]::new()
            $script:anyUseNewEnv = $false
            Mock -CommandName Start-DetachedDesktopExecutable -MockWith {
                $script:started.Add($FilePath)
            }
            Mock -CommandName Start-Process -MockWith {
                $argText = if ($ArgumentList) { ' ' + ($ArgumentList -join ' ') } else { '' }
                $script:started.Add("$FilePath$argText")
                if ($UseNewEnvironment) { $script:anyUseNewEnv = $true }
            }

            $closed = @(
                [pscustomobject]@{ Target = 'Cursor'; AppKey = 'cursor.exe'; DisplayName = 'Cursor'; DesktopExecutablePath = 'C:\Cursor\Cursor.exe'; IsStoreCodex = $false },
                [pscustomobject]@{ Target = 'Codex'; AppKey = 'codex-desktop'; DisplayName = 'Codex'; DesktopExecutablePath = 'D:\WindowsApps\OpenAI.Codex_1.2.3.4_x64__dummy\app\ChatGPT.exe'; IsStoreCodex = $true },
                [pscustomobject]@{ Target = 'Antigravity'; AppKey = 'antigravity.exe'; DisplayName = 'Antigravity'; DesktopExecutablePath = 'C:\AG\Antigravity.exe'; IsStoreCodex = $false },
                [pscustomobject]@{ Target = 'Antigravity'; AppKey = 'antigravity ide.exe'; DisplayName = 'Antigravity IDE'; DesktopExecutablePath = 'D:\AG\Antigravity IDE.exe'; IsStoreCodex = $false }
            )
            # Antigravity は既起動スキップかつ IncompleteTargets にも含まれるため、再起動済みリストから外して手動再起動案内を残す
            $restarted = @(Restart-ClosedAiApps -ClosedDesktopApps $closed -IncompleteTargets @('Antigravity'))
            ($restarted -join ',') | Should Be 'Cursor,Codex'
            $script:started.Count | Should Be 3
            $script:started[0] | Should Be 'C:\Cursor\Cursor.exe'
            $script:started[1] | Should Be 'explorer.exe shell:AppsFolder\OpenAI.Codex_dummy!App'
            $script:started[2] | Should Be 'D:\AG\Antigravity IDE.exe'
            $script:anyUseNewEnv | Should Be $false
            Assert-MockCalled -CommandName Start-DetachedDesktopExecutable -Times 2 -Scope It
            Assert-MockCalled -CommandName Sync-ProcessEnvironmentFromRegistry -Times 2 -Scope It
            Assert-MockCalled -CommandName Get-StoreCodexPackageFamilyName -Times 0 -Scope It

            # IncompleteTargets なしでも既に起動中でスキップした場合は再起動済み扱いにしないこと
            $skippedRestart = @(Restart-ClosedAiApps -ClosedDesktopApps @([pscustomobject]@{ Target = 'Antigravity'; AppKey = 'antigravity.exe'; DisplayName = 'Antigravity'; DesktopExecutablePath = 'C:\AG\Antigravity.exe'; IsStoreCodex = $false }))
            @($skippedRestart).Count | Should Be 0

            # 分離起動が失敗した場合は RestartedTargets から除外し、手動再起動の通知を残すこと
            Mock -CommandName Start-DetachedDesktopExecutable -MockWith { throw 'detached launch failed' }
            $failNotices = [Collections.Generic.List[string]]::new()
            $failedRestart = @(Restart-ClosedAiApps -ClosedDesktopApps @([pscustomobject]@{ Target = 'Cursor'; AppKey = 'cursor.exe'; DisplayName = 'Cursor'; DesktopExecutablePath = 'C:\Cursor\Cursor.exe'; IsStoreCodex = $false }) -Notices $failNotices)
            @($failedRestart).Count | Should Be 0
            ($failNotices -join "`n") | Should Match 'Cursor の自動再起動に失敗しました'
            ($failNotices -join "`n") | Should Match 'detached launch failed'

            $notices = @(Get-EnvironmentPendingNotices -DestinationRoot $TestDrive -Targets @('Cursor', 'Codex', 'Antigravity') -PackageIds @('mcp.serena') -RestartedTargets $restarted -SkipEnvironmentProbe)
            ($notices -join "`n") | Should Match 'Antigravity を再起動'
            ($notices -join "`n") | Should Not Match 'Cursor を再起動'
            ($notices -join "`n") | Should Not Match 'Codex を再起動'
        }
    }

    Context 'Get-StoreCodexAppId' {
        It 'resolves Store Codex Application Id dynamically from AppxManifest.xml' {
            $pkgDir = Join-Path $TestDrive 'store-codex-pkg'
            New-Item -ItemType Directory -Force -Path $pkgDir | Out-Null
            $manifestXml = @'
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10">
  <Applications>
    <Application Id="HiddenHelper" Executable="app/ChatGPT.exe">
      <uap:VisualElements DisplayName="Hidden" AppListEntry="none" />
    </Application>
    <Application Id="CustomMainApp" Executable="app/ChatGPT.exe">
      <uap:VisualElements DisplayName="Codex" />
    </Application>
  </Applications>
</Package>
'@
            [IO.File]::WriteAllText((Join-Path $pkgDir 'AppxManifest.xml'), $manifestXml, [Text.UTF8Encoding]::new($false))
            (Get-StoreCodexAppId -InstallLocation $pkgDir) | Should Be 'CustomMainApp'
            (Get-StoreCodexAppId -InstallLocation (Join-Path $TestDrive 'missing')) | Should Be 'App'
        }

        It 'resolves Store Codex PackageFamilyName and InstallLocation from executable path and syncs User env vars without clobbering USERNAME or PSModulePath' {
            $resolved = Resolve-StorePackageFromExecutablePath -ExecutablePath 'D:\Program Files\WindowsApps\OpenAI.Codex_26.1218.14179.0_x64__2p2nqsd0c76g0\app\ChatGPT.exe'
            $resolved.PackageFamilyName | Should Be 'OpenAI.Codex_2p2nqsd0c76g0'
            $resolved.InstallLocation | Should Be 'D:\Program Files\WindowsApps\OpenAI.Codex_26.1218.14179.0_x64__2p2nqsd0c76g0'
            (Resolve-StorePackageFromExecutablePath -ExecutablePath 'C:\Cursor\Cursor.exe') | Should Be $null

            $tempKey = 'AI_SKILLS_SYNC_TEST_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
            $origUserName = [Environment]::GetEnvironmentVariable('USERNAME', 'Process')
            $origArch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE', 'Process')
            $origPsMod = [Environment]::GetEnvironmentVariable('PSModulePath', 'Process')
            $machinePsMod = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine')
            try {
                [Environment]::SetEnvironmentVariable($tempKey, 'synced-value', 'User')
                [Environment]::SetEnvironmentVariable($tempKey, $null, 'Process')
                Sync-ProcessEnvironmentFromRegistry
                [Environment]::GetEnvironmentVariable($tempKey, 'Process') | Should Be 'synced-value'
                [Environment]::GetEnvironmentVariable('USERNAME', 'Process') | Should Be $origUserName
                [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE', 'Process') | Should Be $origArch
                if (-not [string]::IsNullOrWhiteSpace($machinePsMod)) {
                    $firstMachineMod = ($machinePsMod -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1).Trim()
                    if ($firstMachineMod) {
                        ([Environment]::GetEnvironmentVariable('PSModulePath', 'Process') -split ';') -contains $firstMachineMod | Should Be $true
                    }
                }
            }
            finally {
                [Environment]::SetEnvironmentVariable($tempKey, $null, 'User')
                [Environment]::SetEnvironmentVariable($tempKey, $null, 'Process')
                [Environment]::SetEnvironmentVariable('PSModulePath', $origPsMod, 'Process')
            }
        }
    }

    Context 'Invoke-SkillSelectionChanges integration' {
        It 'forwards -WhatIf and suppresses checklist, and prints checklist for already-applied targets on mid-run cancel' {
            $script:capturedWhatIf = $false
            $script:checklistCalled = $false
            Mock -CommandName Invoke-AiAppShutdownPrompt -MockWith {
                $script:capturedWhatIf = [bool]$WhatIf
                return (New-AiAppShutdownResult -Action 'Continue')
            }
            Mock -CommandName Invoke-SkillManagerOperation -MockWith { }
            Mock -CommandName Write-SkillNextStepsChecklist -MockWith { $script:checklistCalled = $true }

            $changesWhatIf = [pscustomobject]@{
                HasChanges = $true
                Items = @([pscustomobject]@{ Target = 'Cursor'; Changes = [pscustomobject]@{ InstallIds = @('cursor.wpf-polish'); ReinstallIds = @(); UninstallIds = @() } })
            }
            Invoke-SkillSelectionChanges -TargetChanges $changesWhatIf -RepositoryRoot $repositoryRoot -DestinationRoot $TestDrive -WhatIf
            $script:capturedWhatIf | Should Be $true
            $script:checklistCalled | Should Be $false

            Mock -CommandName Test-IsRealUserProfileRoot -MockWith { $true }
            $script:opIndex = 0
            Mock -CommandName Invoke-SkillManagerOperation -MockWith {
                $script:opIndex++
                if ($script:opIndex -eq 1) {
                    if ($null -ne $OperationResult) {
                        $OperationResult['Canceled'] = $false
                        $OperationResult['OperationPackageIds'] = @('cursor.wpf-polish')
                        $OperationResult['Notices'] = @()
                    }
                    return
                }
                if ($null -ne $OperationResult) { $OperationResult['Canceled'] = $true }
            }
            $script:checklistItems = @()
            Mock -CommandName Write-SkillNextStepsChecklist -MockWith { $script:checklistItems = @($Items) }

            $changesCancel = [pscustomobject]@{
                HasChanges = $true
                Items = @([pscustomobject]@{ Target = 'Cursor'; Changes = [pscustomobject]@{ InstallIds = @('cursor.wpf-polish'); ReinstallIds = @('cursor.wpf-app-design'); UninstallIds = @() } })
            }
            Invoke-SkillSelectionChanges -TargetChanges $changesCancel -RepositoryRoot $repositoryRoot -DestinationRoot $TestDrive -PromptForForce
            ($script:checklistItems -join "`n") | Should Match 'Cursor を再起動'

            # 終了確認で C（中止）が選ばれた場合、ShutdownCanceled = $true が呼び出し元へ返り選択保持できること
            Mock -CommandName Invoke-AiAppShutdownPrompt -MockWith { return (New-AiAppShutdownResult -Action 'Canceled') }
            $selResult = @{}
            Invoke-SkillSelectionChanges -TargetChanges $changesCancel -RepositoryRoot $repositoryRoot -DestinationRoot $TestDrive -SelectionResult $selResult
            [bool]$selResult['ShutdownCanceled'] | Should Be $true
        }
    }
}
