[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ArtifactPath,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Reason,

    [Parameter(Mandatory = $true)]
    [switch]$ApproveDiscard
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-GitCommand {
    param(
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = 'git'
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.ArgumentList.Add('-C')
    $startInfo.ArgumentList.Add($WorkingDirectory)
    foreach ($argument in $Arguments) {
        $startInfo.ArgumentList.Add($argument)
    }

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw 'git processを開始できませんでした。'
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult().TrimEnd()
        $stderr = $stderrTask.GetAwaiter().GetResult().TrimEnd()
        $exitCode = $process.ExitCode
    }
    finally {
        $process.Dispose()
    }

    $output = if ($exitCode -eq 0) {
        $stdout
    }
    else {
        @($stdout, $stderr) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Join-String -Separator ([Environment]::NewLine)
    }
    [pscustomobject]@{
        ExitCode = $exitCode
        Output   = $output
    }
}

function Assert-GitSuccess {
    param([Parameter(Mandatory = $true)]$Result, [Parameter(Mandatory = $true)][string]$Operation)
    if ($Result.ExitCode -ne 0) {
        throw "GIT_OPERATION_FAILED: $Operation`n$($Result.Output)"
    }
}

function Test-RegisteredGitWorktree {
    param(
        [Parameter(Mandatory = $true)][string]$Primary,
        [Parameter(Mandatory = $true)][string]$Worktree
    )

    $list = Invoke-GitCommand -WorkingDirectory $Primary -Arguments @('worktree', 'list', '--porcelain')
    if ($list.ExitCode -ne 0) {
        throw "GIT_WORKTREE_LIST_FAILED: $($list.Output)"
    }

    $normalizedWorktree = ([System.IO.Path]::GetFullPath($Worktree)).TrimEnd('\')
    foreach ($line in ($list.Output -split "`r?`n")) {
        if (-not $line.StartsWith('worktree ')) {
            continue
        }

        $candidate = ([System.IO.Path]::GetFullPath($line.Substring(9).Trim())).TrimEnd('\')
        if ($candidate -eq $normalizedWorktree) {
            return $true
        }
    }

    return $false
}

if (-not $ApproveDiscard) {
    throw 'APPROVAL_REQUIRED: Codexレビュー後に-ApproveDiscardを指定してください。'
}
if ($Reason -match '[\r\n]') {
    throw 'INVALID_REASON: reasonに改行は指定できません。'
}

$artifact = [System.IO.Path]::GetFullPath($ArtifactPath)
$statePath = Join-Path $artifact 'delegation-repository-state.json'
if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
    throw "DELEGATION_STATE_NOT_FOUND: $statePath"
}

$state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
$repositoryKind = [string]$state.repositoryKind
if ($repositoryKind -match '^\d+$') {
    $repositoryKind = switch ([int]$repositoryKind) {
        0 { 'Git' }
        1 { 'Svn' }
        default { $repositoryKind }
    }
}
if ($repositoryKind -ne 'Git') {
    throw "REPOSITORY_NOT_GIT: repositoryKind=$($state.repositoryKind)"
}

$primary = [System.IO.Path]::GetFullPath([string]$state.primaryWorkspace)
$expectedWorktree = [System.IO.Path]::GetFullPath((Join-Path $artifact 'worktree'))
$recordedWorktree = [System.IO.Path]::GetFullPath([string]$state.delegatedWorktree)
if ($primary -eq $recordedWorktree) {
    throw 'DELEGATED_PATH_NOT_DISTINCT: primary workspaceとdelegated worktreeは別である必要があります。'
}
if (-not $recordedWorktree.Equals($expectedWorktree, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "WORKTREE_NOT_ARTIFACT_OWNED: delegated worktreeは${expectedWorktree}である必要があります (recorded=$recordedWorktree)"
}
if (-not (Test-Path -LiteralPath $primary -PathType Container)) {
    throw "PRIMARY_NOT_FOUND: $primary"
}
if (-not (Test-Path -LiteralPath $recordedWorktree -PathType Container)) {
    throw "WORKTREE_NOT_FOUND: ${recordedWorktree}。自動pruneは行いません。手動でGit worktree登録を確認してください。"
}
if (-not (Test-RegisteredGitWorktree -Primary $primary -Worktree $recordedWorktree)) {
    throw "WORKTREE_NOT_REGISTERED: Gitが${recordedWorktree}をprimary repositoryの登録済みworktreeとして報告しません。自動pruneは行いません。"
}

$changedTracked = Invoke-GitCommand -WorkingDirectory $recordedWorktree -Arguments @('diff', '--name-only', 'HEAD', '--')
Assert-GitSuccess $changedTracked 'changed tracked files'
$changedUntracked = Invoke-GitCommand -WorkingDirectory $recordedWorktree -Arguments @('ls-files', '--others', '--exclude-standard')
Assert-GitSuccess $changedUntracked 'changed untracked files'
$changed = @(
    $changedTracked.Output -split "`r?`n"
    $changedUntracked.Output -split "`r?`n"
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Replace('\', '/') } | Sort-Object -Unique

$status = Invoke-GitCommand -WorkingDirectory $recordedWorktree -Arguments @('status', '--porcelain=v1', '--untracked-files=all')
Assert-GitSuccess $status 'delegated worktree status'
$diffStat = Invoke-GitCommand -WorkingDirectory $recordedWorktree -Arguments @('diff', '--no-ext-diff', '--stat', 'HEAD', '--')
Assert-GitSuccess $diffStat 'delegated worktree diff stat'

$timestamp = [DateTime]::UtcNow.ToString('O')
$audit = [ordered]@{
    artifactPath = $artifact
    primaryWorkspace = $primary
    delegatedWorktree = $recordedWorktree
    reason = $Reason
    abandonedAtUtc = $timestamp
    changedFiles = @($changed)
}
$audit | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $artifact 'abandon-audit.json') -Encoding utf8
Set-Content -LiteralPath (Join-Path $artifact 'abandon-status.txt') -Value $status.Output -Encoding utf8
Set-Content -LiteralPath (Join-Path $artifact 'abandon-diff.stat.txt') -Value $diffStat.Output -Encoding utf8
Set-Content -LiteralPath (Join-Path $artifact 'abandon-reason.txt') -Value $Reason -Encoding utf8
Set-Content -LiteralPath (Join-Path $artifact 'abandon-worktree-path.txt') -Value $recordedWorktree -Encoding utf8
Set-Content -LiteralPath (Join-Path $artifact 'abandon-timestamp.txt') -Value $timestamp -Encoding utf8

$remove = Invoke-GitCommand -WorkingDirectory $primary -Arguments @('worktree', 'remove', '--force', $recordedWorktree)
Assert-GitSuccess $remove 'remove delegated worktree'
$integration = [ordered]@{
    status = 'Abandoned'
    reason = $Reason
    primaryWorkspace = $primary
    worktreeRetained = $false
    cleanup = 'Removed'
    cleanupResult = 'Delegated worktree removed after explicit abandon'
    abandonedAtUtc = $timestamp
}
$integration | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $artifact 'integration-result.json') -Encoding utf8
Write-Output "ABANDONED worktree=$recordedWorktree"
