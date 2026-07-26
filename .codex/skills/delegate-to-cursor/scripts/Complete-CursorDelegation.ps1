[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ArtifactPath,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string[]]$AllowedPath,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$CommitMessage,

    [Parameter(Mandatory = $true)]
    [switch]$Approve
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

if (-not $Approve) {
    throw 'APPROVAL_REQUIRED: Codexレビュー後に-Approveを指定してください。'
}
if ($CommitMessage -match '[\r\n]') {
    throw 'INVALID_COMMIT_MESSAGE: commit messageに改行は指定できません。'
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
$worktree = [System.IO.Path]::GetFullPath([string]$state.delegatedWorktree)
if (-not (Test-Path -LiteralPath $primary -PathType Container)) { throw "PRIMARY_NOT_FOUND: $primary" }
if (-not (Test-Path -LiteralPath $worktree -PathType Container)) { throw "WORKTREE_NOT_FOUND: $worktree" }

$primaryStatus = Invoke-GitCommand -WorkingDirectory $primary -Arguments @('status', '--porcelain=v1', '--untracked-files=all')
Assert-GitSuccess $primaryStatus 'primary status'
if (-not [string]::IsNullOrWhiteSpace($primaryStatus.Output)) {
    throw 'PRIMARY_NOT_CLEAN: primary workspaceを変更せずに統合するため、clean状態が必要です。'
}

$worktreeStatus = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('status', '--porcelain=v1', '--untracked-files=all')
Assert-GitSuccess $worktreeStatus 'delegated worktree status'
if ($worktreeStatus.Output -match '(^|\r?\n).{0,2}(UU|AA|DD|AU|UD|UA|DU|DA|DC|CD)\s') {
    throw 'WORKTREE_CONFLICT: 未解決conflictがあるためcommitしません。'
}

$changedTracked = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('diff', '--name-only', 'HEAD', '--')
Assert-GitSuccess $changedTracked 'changed tracked files'
$changedUntracked = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('ls-files', '--others', '--exclude-standard')
Assert-GitSuccess $changedUntracked 'changed untracked files'
$changed = @(
    $changedTracked.Output -split "`r?`n"
    $changedUntracked.Output -split "`r?`n"
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Replace('\', '/') } | Sort-Object -Unique
$changed = @($changed)
if ($changed.Count -eq 0) { throw 'NO_CHANGES: Cursorの変更がありません。' }

$worktreeRoot = ([System.IO.Path]::GetFullPath($worktree)).TrimEnd('\') + '\'
$allowed = @($AllowedPath | ForEach-Object {
        $candidate = $_.Replace('/', '\')
        if ([System.IO.Path]::IsPathRooted($candidate)) {
            $full = [System.IO.Path]::GetFullPath($candidate)
        }
        else {
            $full = [System.IO.Path]::GetFullPath((Join-Path $worktree $candidate))
        }
        if (-not $full.StartsWith($worktreeRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "ALLOWED_PATH_OUTSIDE_WORKTREE: $candidate"
        }
        $full.Substring($worktreeRoot.Length).Replace('\', '/')
    }) | Sort-Object -Unique

$unexpected = @($changed | Where-Object { $allowed -notcontains $_ })
if ($unexpected.Count -gt 0) {
    throw "UNEXPECTED_FILES: $($unexpected -join ', ')"
}

foreach ($relativePath in $changed) {
    $candidatePath = Join-Path $worktree ($relativePath.Replace('/', '\'))
    if (-not (Test-Path -LiteralPath $candidatePath -PathType Leaf)) { continue }
    try {
        $content = [System.IO.File]::ReadAllText($candidatePath)
    }
    catch {
        continue
    }
    if ($content -match '(?m)^<<<<<<<|^=======$|^>>>>>>>') {
        throw "CONFLICT_MARKER: $relativePath に未解決conflict markerがあります。"
    }
    if ($content -match '(?im)-----BEGIN (?:RSA |OPENSSH |EC |DSA )?PRIVATE KEY-----|AKIA[0-9A-Z]{16}') {
        throw "SECRET_DETECTED: $relativePath に高信頼の秘密情報パターンがあります。"
    }
}

$diffCheck = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('diff', '--check', 'HEAD', '--')
Assert-GitSuccess $diffCheck 'diff check'

$worktreeHeadResult = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('rev-parse', 'HEAD')
Assert-GitSuccess $worktreeHeadResult 'worktree HEAD'
$manifest = [ordered]@{
    artifactPath = $artifact
    primaryWorkspace = $primary
    delegatedWorktree = $worktree
    allowedPaths = @($allowed)
    changedFiles = @($changed)
    worktreeHeadBeforeCommit = $worktreeHeadResult.Output.Trim()
    reviewedAtUtc = [DateTime]::UtcNow.ToString('O')
    commitMessage = $CommitMessage
}
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $artifact 'delegation-manifest.json') -Encoding utf8

$add = Invoke-GitCommand -WorkingDirectory $worktree -Arguments (@('add', '--') + @($allowed))
Assert-GitSuccess $add 'stage approved files'
$cached = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('diff', '--cached', '--quiet')
if ($cached.ExitCode -eq 0) { throw 'NO_STAGED_CHANGES: 承認対象にstageされた変更がありません。' }
if ($cached.ExitCode -gt 1) { Assert-GitSuccess $cached 'staged diff check' }

$commit = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('commit', '-m', $CommitMessage)
Assert-GitSuccess $commit 'local checkpoint commit'
$commitShaResult = Invoke-GitCommand -WorkingDirectory $worktree -Arguments @('rev-parse', 'HEAD')
Assert-GitSuccess $commitShaResult 'checkpoint SHA'
$commitSha = $commitShaResult.Output.Trim()
Set-Content -LiteralPath (Join-Path $artifact 'accepted-commit.txt') -Value $commitSha -Encoding utf8

$cherryPick = Invoke-GitCommand -WorkingDirectory $primary -Arguments @('cherry-pick', $commitSha)
if ($cherryPick.ExitCode -ne 0) {
    $result = [ordered]@{ status = 'Conflict'; commitSha = $commitSha; output = $cherryPick.Output; worktreeRetained = $true }
    $result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $artifact 'integration-result.json') -Encoding utf8
    throw "INTEGRATION_CONFLICT: cherry-pickを完了できません。primaryの状態を保持し、worktreeを削除しません。`n$($cherryPick.Output)"
}

$primaryAfter = Invoke-GitCommand -WorkingDirectory $primary -Arguments @('status', '--porcelain=v1', '--untracked-files=all')
Assert-GitSuccess $primaryAfter 'primary post-integration status'
if (-not [string]::IsNullOrWhiteSpace($primaryAfter.Output)) {
    throw 'PRIMARY_NOT_CLEAN_AFTER_INTEGRATION: primaryをcleanにできないためworktreeを削除しません。'
}

$remove = Invoke-GitCommand -WorkingDirectory $primary -Arguments @('worktree', 'remove', $worktree)
Assert-GitSuccess $remove 'remove delegated worktree'
$integration = [ordered]@{ status = 'Integrated'; commitSha = $commitSha; primaryWorkspace = $primary; worktreeRetained = $false; cleanup = 'Removed'; cleanupResult = 'Delegated worktree removed after clean integration' }
$integration | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $artifact 'integration-result.json') -Encoding utf8
Write-Output "INTEGRATED commit=$commitSha"
