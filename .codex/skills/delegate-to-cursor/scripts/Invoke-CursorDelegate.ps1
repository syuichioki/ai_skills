[CmdletBinding(DefaultParameterSetName = 'Delegate')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Delegate')]
    [ValidateNotNullOrEmpty()]
    [string]$Workspace,

    [Parameter(Mandatory, ParameterSetName = 'Delegate')]
    [Alias('PlanPath')]
    [ValidateNotNullOrEmpty()]
    [string]$BriefPath,

    # 計画済みの通常実装は Composer 2.5 を既定にし、呼出し側は必要な場合だけ明示的に上書きします。
    [Parameter(ParameterSetName = 'Delegate')]
    [string]$Model = 'composer-2.5',

    [Parameter(ParameterSetName = 'Delegate')]
    [string]$AdditionalInstructions,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$UseWorktree,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateNotNullOrEmpty()]
    [string]$WorktreeName,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$Force,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$DisableSandbox,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateNotNullOrEmpty()]
    [string]$ArtifactRoot = (Join-Path $env:USERPROFILE '.codex\delegations'),

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')]
    [string]$TaskId = ("{0}-{1}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N')),

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$VerboseEvents,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateSet('default', 'plan', 'ask')]
    [string]$Mode = 'default',

    [Parameter(Mandatory, ParameterSetName = 'ListModels')]
    [switch]$ListModels,

    [ValidateNotNullOrEmpty()]
    [string]$CursorCommand = 'agent'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$formatterPath = Join-Path $PSScriptRoot 'CursorStreamFormatter.psm1'
Import-Module $formatterPath -Force

function Get-CursorExecutable {
    param([Parameter(Mandatory)][string]$CommandName)

    # PATH 上の shim と明示的な実行ファイルを同じ方法で解決します。
    $commandInfo = Get-Command -Name $CommandName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $commandInfo) {
        throw "Cursor CLI command '$CommandName' was not found. Install the Cursor CLI and reopen PowerShell, add its location to PATH, or pass -CursorCommand with its full path."
    }

    if ($commandInfo.CommandType -notin @('Application', 'ExternalScript')) {
        throw "Cursor CLI command '$CommandName' resolves to '$($commandInfo.CommandType)', not an executable command. Pass -CursorCommand with the Cursor CLI executable path."
    }

    # `agent` は Windows では agent.ps1 shim として登録される場合があります。ProcessStartInfo
    # から .ps1 を直接起動できないため、現在の PowerShell 実行ファイルを明示します。
    if ([IO.Path]::GetExtension($commandInfo.Source) -ieq '.ps1') {
        return [pscustomobject]@{
            FileName = (Get-Process -Id $PID).Path
            PrefixArguments = @('-NoProfile', '-File', $commandInfo.Source)
            DisplayName = $commandInfo.Source
        }
    }

    return [pscustomobject]@{
        FileName = $commandInfo.Source
        PrefixArguments = @()
        DisplayName = $commandInfo.Source
    }
}

function Clear-ExpiredArtifacts {
    param([Parameter(Mandatory)][string]$RootPath)

    # 直接の子ディレクトリだけを対象にし、リンク先や root 外を削除しません。
    $cutoff = (Get-Date).AddDays(-7)
    $rootWithSeparator = $RootPath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    foreach ($directory in Get-ChildItem -LiteralPath $RootPath -Directory -Force) {
        if ($directory.LastWriteTime -ge $cutoff -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            continue
        }

        $fullPath = [System.IO.Path]::GetFullPath($directory.FullName)
        if (-not $fullPath.StartsWith($rootWithSeparator, [StringComparison]::OrdinalIgnoreCase)) {
            Write-Warning "Skipping artifact cleanup outside root: $fullPath"
            continue
        }

        Remove-Item -LiteralPath $fullPath -Recurse -Force
        Write-Host "[Cursor][CLEANUP] 7日を超えた成果物を削除しました: $($directory.Name)"
    }
}

function Get-GitOutput {
    param(
        [Parameter(Mandatory)][string]$WorkspacePath,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    & git -C $WorkspacePath @Arguments 2>&1 | Out-String
}

function Save-GitSnapshot {
    param(
        [Parameter(Mandatory)][string]$WorkspacePath,
        [Parameter(Mandatory)][string]$ArtifactPath,
        [Parameter(Mandatory)][string]$Suffix
    )

    $isRepository = (& git -C $WorkspacePath rev-parse --is-inside-work-tree 2>$null) -eq 'true'
    if (-not $isRepository) {
        Set-Content -LiteralPath (Join-Path $ArtifactPath "git-status-$Suffix.txt") -Value 'Git repository was not detected.' -Encoding utf8
        return $null
    }

    $status = Get-GitOutput -WorkspacePath $WorkspacePath -Arguments @('status', '--porcelain=v1', '--branch')
    $diffStat = Get-GitOutput -WorkspacePath $WorkspacePath -Arguments @('diff', '--no-ext-diff', '--stat')
    Set-Content -LiteralPath (Join-Path $ArtifactPath "git-status-$Suffix.txt") -Value $status -Encoding utf8
    Set-Content -LiteralPath (Join-Path $ArtifactPath "git-diff-$Suffix.stat.txt") -Value $diffStat -Encoding utf8
    return $status
}

function Write-CursorResult {
    param(
        [Parameter(Mandatory)][string]$ResultPath,
        [Parameter(Mandatory)][string]$WorkspacePath,
        [Parameter(Mandatory)][string]$ArtifactPath,
        [Parameter(Mandatory)][string]$ModelName,
        [Parameter(Mandatory)][datetime]$StartedAt,
        [Parameter(Mandatory)][datetime]$EndedAt,
        [Parameter(Mandatory)][int]$ExitCode,
        [Parameter(Mandatory)][string]$CommandLine,
        [Parameter(Mandatory)][psobject]$State,
        [AllowNull()][string]$BeforeStatus,
        [AllowNull()][string]$AfterStatus
    )

    # 実行前後の status 行だけを比較し、既存の未コミット変更と今回の差分を区別しやすくします。
    $baselineDifference = if ($null -eq $BeforeStatus -or $null -eq $AfterStatus) {
        'Git repository was not detected.'
    }
    else {
        $comparison = Compare-Object -ReferenceObject @($BeforeStatus -split "`r?`n" | Where-Object { $_ }) -DifferenceObject @($AfterStatus -split "`r?`n" | Where-Object { $_ })
        if ($null -eq $comparison) { 'No git-status line changed from the baseline.' } else { ($comparison | Out-String).TrimEnd() }
    }

    $resultText = if ([string]::IsNullOrWhiteSpace($State.FinalResult)) { 'Cursor did not emit a result event.' } else { $State.FinalResult }
    $messageText = if ([string]::IsNullOrWhiteSpace($State.FinalMessage)) { 'Cursor did not emit a final assistant message.' } else { $State.FinalMessage }
    $content = @"
# Cursor Implementation Result

## Execution

- Workspace: $WorkspacePath
- Model: $ModelName
- Started: $($StartedAt.ToString('o'))
- Ended: $($EndedAt.ToString('o'))
- Exit code: $ExitCode
- JSON parse warnings: $($State.ParseFailures)

## Command

~~~text
$CommandLine
~~~

## Cursor Result

$resultText

## Cursor Final Message

$messageText

## Git Status Difference From Baseline

~~~text
$baselineDifference
~~~

## Artifacts

- Artifact directory: $ArtifactPath
- Brief: implementation-brief.md
- Raw stdout JSONL: cursor-raw.jsonl
- Raw stderr: cursor-stderr.log
- Git baseline: git-status-before.txt, git-diff-before.stat.txt
- Git after execution: git-status-after.txt, git-diff-after.stat.txt
"@
    Set-Content -LiteralPath $ResultPath -Value $content -Encoding utf8
}

function Start-CursorStreamingProcess {
    param(
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$RawJsonPath,
        [Parameter(Mandatory)][string]$StderrPath,
        [Parameter(Mandatory)][psobject]$State,
        [switch]$VerboseEvents
    )

    # ArgumentList と非同期読み取りにより、空白を含む引数を壊さず stdout/stderr の詰まりを防ぎます。
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Executable
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $startInfo.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($argument in $Arguments) {
        [void]$startInfo.ArgumentList.Add($argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    $stdoutWriter = [IO.StreamWriter]::new($RawJsonPath, $false, $utf8NoBom)
    $stderrWriter = [IO.StreamWriter]::new($StderrPath, $false, $utf8NoBom)
    try {
        if (-not $process.Start()) {
            throw 'Cursor process could not be started.'
        }

        # ReadLineAsync を2系統で待ち、PowerShell のイベントrunspaceを介さずに両ストリームを消費します。
        $stdoutTask = $process.StandardOutput.ReadLineAsync()
        $stderrTask = $process.StandardError.ReadLineAsync()
        $stdoutClosed = $false
        $stderrClosed = $false
        $handleLine = {
            param([string]$Stream, [string]$Line)

            if ($Stream -eq 'stdout') {
                $stdoutWriter.WriteLine($Line)
                $stdoutWriter.Flush()
                foreach ($message in @(ConvertFrom-CursorStreamLine -Line $Line -State $State -VerboseEvents:$VerboseEvents)) {
                    Write-Host $message
                }
            }
            else {
                $stderrWriter.WriteLine($Line)
                $stderrWriter.Flush()
                Write-Host (Format-CursorStderrLine -Line $Line)
            }
        }

        do {
            $pendingTasks = [System.Collections.Generic.List[System.Threading.Tasks.Task]]::new()
            if (-not $stdoutClosed) {
                [void]$pendingTasks.Add($stdoutTask)
            }
            if (-not $stderrClosed) {
                [void]$pendingTasks.Add($stderrTask)
            }
            if ($pendingTasks.Count -gt 0) {
                [System.Threading.Tasks.Task]::WaitAny($pendingTasks.ToArray(), 100) | Out-Null
            }

            if (-not $stdoutClosed -and $stdoutTask.IsCompleted) {
                $line = $stdoutTask.GetAwaiter().GetResult()
                if ($null -eq $line) {
                    $stdoutClosed = $true
                }
                else {
                    & $handleLine 'stdout' $line
                    $stdoutTask = $process.StandardOutput.ReadLineAsync()
                }
            }

            if (-not $stderrClosed -and $stderrTask.IsCompleted) {
                $line = $stderrTask.GetAwaiter().GetResult()
                if ($null -eq $line) {
                    $stderrClosed = $true
                }
                else {
                    & $handleLine 'stderr' $line
                    $stderrTask = $process.StandardError.ReadLineAsync()
                }
            }
        } while (-not ($process.HasExited -and $stdoutClosed -and $stderrClosed))

        return $process.ExitCode
    }
    finally {
        $stdoutWriter.Dispose()
        $stderrWriter.Dispose()
        $process.Dispose()
    }
}

try {
    $cursorInvocation = Get-CursorExecutable -CommandName $CursorCommand

    if ($ListModels) {
        & $cursorInvocation.FileName @($cursorInvocation.PrefixArguments + '--list-models')
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            [Console]::Error.WriteLine("Cursor model listing failed with exit code $exitCode.")
        }

        exit $exitCode
    }

    # 入力と保存先を Cursor 起動前に確定し、失敗時にも対象範囲を明確にします。
    $workspaceFullPath = (Resolve-Path -LiteralPath $Workspace).Path
    if (-not (Test-Path -LiteralPath $workspaceFullPath -PathType Container)) {
        throw "Workspace '$Workspace' is not a directory."
    }

    $briefFullPath = (Resolve-Path -LiteralPath $BriefPath).Path
    if (-not (Test-Path -LiteralPath $briefFullPath -PathType Leaf)) {
        throw "Implementation Brief '$BriefPath' does not exist. Create and review the brief before delegation."
    }

    $artifactRootFullPath = [IO.Path]::GetFullPath($ArtifactRoot)
    New-Item -ItemType Directory -Path $artifactRootFullPath -Force | Out-Null
    Clear-ExpiredArtifacts -RootPath $artifactRootFullPath
    $artifactPath = Join-Path $artifactRootFullPath $TaskId
    if (Test-Path -LiteralPath $artifactPath) {
        throw "Artifact directory '$artifactPath' already exists. Specify a unique -TaskId."
    }
    New-Item -ItemType Directory -Path $artifactPath -Force | Out-Null

    $artifactBriefPath = Join-Path $artifactPath 'implementation-brief.md'
    Copy-Item -LiteralPath $briefFullPath -Destination $artifactBriefPath -ErrorAction Stop
    $beforeStatus = Save-GitSnapshot -WorkspacePath $workspaceFullPath -ArtifactPath $artifactPath -Suffix 'before'

    $delegationPrompt = @"
[CODEX_DELEGATED_TASK]

You are the implementation worker. Read and follow the approved Cursor Implementation Brief at:
$artifactBriefPath

The brief is supplied as approved read-only context. Work only in the supplied workspace. Implement the brief, run its verification commands, and make only straightforward fixes for failures caused by your changes. Do not alter the brief, redefine requirements, make unplanned architectural decisions, commit, push, or modify files outside the workspace.

At the end, report in Japanese using these headings: Changed Files, Commands and Results, Deviations from Brief, Issues / Uncertainties.
"@
    if (-not [string]::IsNullOrWhiteSpace($AdditionalInstructions)) {
        $delegationPrompt += "`nAdditional approved instructions:`n$AdditionalInstructions"
    }

    $cursorArguments = @('--workspace', $workspaceFullPath, '--trust', '--print', '--output-format', 'stream-json', '--stream-partial-output')
    if ($Mode -ne 'default') {
        $cursorArguments += @('--mode', $Mode)
    }
    if (-not [string]::IsNullOrWhiteSpace($Model)) {
        $cursorArguments += @('--model', $Model)
    }
    if ($UseWorktree) {
        if ([string]::IsNullOrWhiteSpace($WorktreeName)) {
            $cursorArguments += '--worktree'
        }
        else {
            $cursorArguments += @('--worktree', $WorktreeName)
        }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($WorktreeName)) {
        throw '-WorktreeName requires -UseWorktree.'
    }
    if ($Force) {
        Write-Warning 'Cursor command permission prompts will be force-approved for this invocation.'
        $cursorArguments += '--force'
    }
    if ($DisableSandbox) {
        Write-Warning 'Cursor sandbox is disabled for this invocation.'
        $cursorArguments += @('--sandbox', 'disabled')
    }
    $cursorArguments += $delegationPrompt

    # プロンプト本文は成果物の Brief に残るため、コマンド記録では置換して冗長化を避けます。
    $recordedArguments = @()
    $recordedArguments += $cursorArguments[0..($cursorArguments.Count - 2)]
    $recordedArguments += '[delegation prompt]'
    $commandLine = (@($cursorInvocation.DisplayName) + $recordedArguments) -join ' '
    Set-Content -LiteralPath (Join-Path $artifactPath 'cursor-command.txt') -Value $commandLine -Encoding utf8

    $startedAt = Get-Date
    $state = New-CursorStreamState
    Write-Host "[Cursor][START] 成果物: $artifactPath"
    $processArguments = @()
    $processArguments += $cursorInvocation.PrefixArguments
    $processArguments += $cursorArguments
    $exitCode = Start-CursorStreamingProcess -Executable $cursorInvocation.FileName -Arguments $processArguments -RawJsonPath (Join-Path $artifactPath 'cursor-raw.jsonl') -StderrPath (Join-Path $artifactPath 'cursor-stderr.log') -State $state -VerboseEvents:$VerboseEvents
    $endedAt = Get-Date
    $afterStatus = Save-GitSnapshot -WorkspacePath $workspaceFullPath -ArtifactPath $artifactPath -Suffix 'after'
    Write-CursorResult -ResultPath (Join-Path $artifactPath 'cursor-result.md') -WorkspacePath $workspaceFullPath -ArtifactPath $artifactPath -ModelName $Model -StartedAt $startedAt -EndedAt $endedAt -ExitCode $exitCode -CommandLine $commandLine -State $state -BeforeStatus $beforeStatus -AfterStatus $afterStatus

    Write-Host "[Cursor][ARTIFACTS] $artifactPath"
    if ($exitCode -ne 0) {
        [Console]::Error.WriteLine("Cursor delegation failed with exit code $exitCode. Review the artifact directory, then correct the brief or retry.")
    }

    exit $exitCode
}
catch {
    # ErrorActionPreference が呼出し元で Stop の場合でも、失敗理由を端末と成果物へ確実に残します。
    $failure = $_ | Out-String
    [Console]::Error.WriteLine($failure.TrimEnd())
    $artifactVariable = Get-Variable -Name artifactPath -ErrorAction SilentlyContinue
    if ($null -ne $artifactVariable -and (Test-Path -LiteralPath $artifactVariable.Value -PathType Container)) {
        Set-Content -LiteralPath (Join-Path $artifactVariable.Value 'delegate-error.txt') -Value $failure -Encoding utf8
    }
    exit 1
}
