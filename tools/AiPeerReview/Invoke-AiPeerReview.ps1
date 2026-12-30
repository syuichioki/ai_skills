#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Codex', 'Cursor', 'Antigravity')][string]$Source,
    [Parameter(Mandatory)][string]$SkillDirectory,
    [string]$RepositoryPath = (Get-Location).ProviderPath,
    [string]$Base,
    [string[]]$Path = @(),
    [ValidatePattern('^[0-9a-f]{64}$')][string]$PreviousHash,
    [ValidateSet('Codex', 'Cursor', 'Antigravity')][string]$ExpectedReviewer,
    [ValidateRange(1, 3600)][int]$TimeoutSeconds = 600,
    [ValidateSet('default', 'low', 'medium', 'high', 'xhigh', 'max')][string]$Effort = 'high',
    [switch]$NoProgressViewer,
    [string]$ReviewContext
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ReviewSettings.ps1')
. (Join-Path $PSScriptRoot 'ReviewInputSafety.ps1')

function Invoke-ReviewGit {
    param([string]$Directory, [string[]]$Arguments, [int[]]$AllowedExitCodes = @(0))

    $start = [Diagnostics.ProcessStartInfo]::new($git)
    foreach ($argument in (@('--literal-pathspecs', '-c', 'core.quotePath=false') + $Arguments)) {
        $start.ArgumentList.Add($argument)
    }
    $start.WorkingDirectory = $Directory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8

    $process = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(60000)) {
            try { $process.Kill($true) } catch [InvalidOperationException] { }
            throw "Git $($Arguments[0]) がタイムアウトしました。"
        }
        [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), 5000)
        if ($AllowedExitCodes -notcontains $process.ExitCode) {
            throw "Git $($Arguments[0]) に失敗しました。$($stderr.Result.Trim())"
        }
        $stdout.Result
    }
    finally {
        $process.Dispose()
    }
}

function Get-ReviewDiff {
    param([string]$Root, [string]$Comparison, [string[]]$Paths)

    $options = @('diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--no-color', '--src-prefix=a/', '--dst-prefix=b/')
    $scope = @('--') + $Paths
    $commit = Invoke-ReviewGit -Directory $Root -Arguments @('rev-parse', '--verify', '--quiet', '--end-of-options', "$Comparison^{commit}") -AllowedExitCodes @(0, 1)
    if (-not $commit -and $Base) { throw "比較元コミットが見つかりません: $Comparison" }
    $stagedArguments = $options + '--cached'
    $stagedNamesArguments = @('diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--name-only', '-z', '--cached')
    if ($commit) {
        $trimmedCommit = $commit.Trim()
        $stagedArguments += $trimmedCommit
        $stagedNamesArguments += $trimmedCommit
    }
    $staged = Invoke-ReviewGit -Directory $Root -Arguments ($stagedArguments + $scope)
    $unstaged = Invoke-ReviewGit -Directory $Root -Arguments ($options + $scope)
    $untracked = Invoke-ReviewGit -Directory $Root -Arguments (@('ls-files', '-z', '--others', '--exclude-standard') + $scope)

    $pathSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $stagedNames = Invoke-ReviewGit -Directory $Root -Arguments ($stagedNamesArguments + $scope)
    $unstagedNames = Invoke-ReviewGit -Directory $Root -Arguments (@('diff', '--no-ext-diff', '--no-textconv', '--no-renames', '--name-only', '-z') + $scope)
    foreach ($rawList in @($stagedNames, $unstagedNames)) {
        foreach ($entry in $rawList.Split([char]0, [StringSplitOptions]::RemoveEmptyEntries)) {
            $trimmed = $entry
            if ($trimmed) { [void]$pathSet.Add($trimmed) }
        }
    }

    $sections = [Collections.Generic.List[string]]::new()
    if ($staged) { $sections.Add("# Staged changes`n$staged") }
    if ($unstaged) { $sections.Add("# Unstaged changes relative to the index`n$unstaged") }
    foreach ($file in $untracked.Split([char]0, [StringSplitOptions]::RemoveEmptyEntries)) {
        $trimmedFile = $file
        if (-not $trimmedFile) { continue }
        $patch = Invoke-ReviewGit -Directory $Root -Arguments ($options + @('--no-index', '--', '/dev/null', $trimmedFile)) -AllowedExitCodes @(0, 1)
        if ($patch) {
            $sections.Add("# Untracked file`n$patch")
            [void]$pathSet.Add($trimmedFile)
        }
    }
    [pscustomobject]@{
        Diff = ($sections -join "`n")
        TargetPaths = @($pathSet | Sort-Object)
    }
}

function Resolve-AiRunnerCli {
    if (-not [string]::IsNullOrWhiteSpace($env:AI_RUNNER_CLI) -and (Test-Path -LiteralPath $env:AI_RUNNER_CLI -PathType Leaf)) {
        return [IO.Path]::GetFullPath($env:AI_RUNNER_CLI)
    }

    $candidates = [Collections.Generic.List[string]]::new()
    # 配布構造: <DestinationRoot>\.codex\tools\ai-peer-review -> 3階層上が <DestinationRoot>
    $codexToolsDir = Split-Path -Parent $PSScriptRoot
    $codexDir = Split-Path -Parent $codexToolsDir
    $destinationRoot = Split-Path -Parent $codexDir
    if ($destinationRoot) {
        $candidates.Add((Join-Path $destinationRoot '.ai-skills\ai-runner\AiRunner.Cli.exe'))
    }
    if ($env:USERPROFILE) {
        $candidates.Add((Join-Path $env:USERPROFILE '.ai-skills\ai-runner\AiRunner.Cli.exe'))
    }
    # リポジトリ直実行時のビルド出力フォールバック
    $repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    if ($repoRoot) {
        $candidates.Add((Join-Path $repoRoot 'tools\AiRunner\src\AiRunner.Cli\bin\Release\net10.0\win-x64\publish\AiRunner.Cli.exe'))
        $candidates.Add((Join-Path $repoRoot 'tools\AiRunner\src\AiRunner.Cli\bin\Debug\net10.0\AiRunner.Cli.exe'))
        $candidates.Add((Join-Path $repoRoot 'tools\AiRunner\src\AiRunner.Cli\bin\Release\net10.0\AiRunner.Cli.exe'))
    }

    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }
    return $null
}

$reviewer = Get-AiPeerReviewSetting -Source $Source -SkillDirectory $SkillDirectory
if (-not $reviewer) { throw "$Source の外部AIレビューの依頼先が設定されていません。Install／ReInstall で選んでください。" }
if ($ExpectedReviewer -and $reviewer -ne $ExpectedReviewer) {
    throw '再レビューの依頼先が初回と異なります。設定を確認してください。'
}

$git = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$workingDirectory = (Resolve-Path -LiteralPath $RepositoryPath).ProviderPath
$root = [IO.Path]::GetFullPath((Invoke-ReviewGit -Directory $workingDirectory -Arguments @('rev-parse', '--show-toplevel')).TrimEnd("`r", "`n"))
$paths = @(
    foreach ($inputPath in $Path) {
        $absolute = [IO.Path]::GetFullPath($inputPath, $root)
        $relative = [IO.Path]::GetRelativePath($root, $absolute).Replace('\', '/')
        if ($relative -eq '..' -or $relative.StartsWith('../') -or [IO.Path]::IsPathRooted($relative)) {
            throw "レビュー対象のパスは作業フォルダ内を指定してください: $inputPath"
        }
        $relative
    }
)
$comparison = if ($Base) { $Base } else { 'HEAD' }
$diffInfo = Get-ReviewDiff -Root $root -Comparison $comparison -Paths $paths
$diff = $diffInfo.Diff
$targetPaths = @($diffInfo.TargetPaths)
if (-not $diff) {
    @{ status = 'no_changes'; reviewer = $reviewer } | ConvertTo-Json -Compress
    return
}
$sha256 = [Security.Cryptography.SHA256]::Create()
try { $diffHash = [BitConverter]::ToString($sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes($diff))).Replace('-', '').ToLowerInvariant() }
finally { $sha256.Dispose() }
if ($PreviousHash -eq $diffHash) {
    @{ status = 'unchanged'; reviewer = $reviewer; diffHash = $diffHash; targetPaths = @($targetPaths) } | ConvertTo-Json -Compress
    return
}

if ([string]::IsNullOrWhiteSpace($ReviewContext)) {
    throw 'レビューを依頼するには、変更の目的と経緯を要約して -ReviewContext に渡してください。'
}

# Inspect both added and removed lines and the conversation summary before creating any input files.
Assert-AiReviewInputSafe -TargetPaths $targetPaths -Diff $diff -Context $ReviewContext

$executable = Find-AiPeerReviewCli -Reviewer $reviewer
if (-not $executable) { throw "$reviewer の CLI を検出できません。外部AIレビューを ReInstall してください。" }

$aiRunnerCli = Resolve-AiRunnerCli
if (-not $aiRunnerCli) {
    throw 'AiRunner.Cli.exe が見つかりません。Manage-Skills.ps1 で外部AIレビューを ReInstall（または tools/AiRunner をビルド）してください。'
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$inputDir = Join-Path $tempRoot ('ai-peer-review-input-' + [guid]::NewGuid().ToString('N'))
try {
    [void][IO.Directory]::CreateDirectory($inputDir)
    $contextFile = Join-Path $inputDir 'context.txt'
    $diffFile = Join-Path $inputDir 'diff.txt'
    $targetPathsFile = Join-Path $inputDir 'target-paths.json'
    $errorFile = Join-Path $inputDir 'error.txt'
    $utf8NoBom = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($contextFile, $ReviewContext.Trim(), $utf8NoBom)
    [IO.File]::WriteAllText($diffFile, $diff, $utf8NoBom)
    [IO.File]::WriteAllText($targetPathsFile, (ConvertTo-Json -InputObject @($targetPaths) -Compress), $utf8NoBom)

    $schemaFile = Join-Path $PSScriptRoot 'review.schema.json'
    $cliArgs = [Collections.Generic.List[string]]::new()
    foreach ($item in @(
        'review',
        '--reviewer', $reviewer,
        '--executable', $executable,
        '--repository', $root,
        '--context-file', $contextFile,
        '--diff-file', $diffFile,
        '--schema-file', $schemaFile,
        '--diff-hash', $diffHash,
        '--target-paths-file', $targetPathsFile,
        '--effort', $Effort,
        '--idle-timeout-seconds', [string]$TimeoutSeconds,
        '--error-file', $errorFile
    )) {
        $cliArgs.Add($item)
    }
    if ($reviewer -eq 'Antigravity') {
        $cliArgs.Add('--settings-file')
        $cliArgs.Add((Join-Path $PSScriptRoot 'antigravity-settings.json'))
    }
    if ($NoProgressViewer) {
        $cliArgs.Add('--no-progress-viewer')
    }

    # stdout は純粋な結果 JSON 1 行のみを受け取り、stderr のリアルタイム進捗は端末へそのまま流す。
    $outputLines = @(& $aiRunnerCli @cliArgs)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        $errorMessage = if (Test-Path -LiteralPath $errorFile -PathType Leaf) {
            [IO.File]::ReadAllText($errorFile, [Text.Encoding]::UTF8).Trim()
        }
        else {
            "$reviewer のレビュー結果を取得できませんでした（終了コード $exitCode）。"
        }
        throw $errorMessage
    }
    ($outputLines -join "`n").Trim()
}
finally {
    if ((Split-Path -Parent ([IO.Path]::GetFullPath($inputDir))) -eq $tempRoot.TrimEnd('\', '/') -and
        (Split-Path -Leaf $inputDir) -match '^ai-peer-review-input-[0-9a-f]{32}$' -and [IO.Directory]::Exists($inputDir)) {
        [IO.Directory]::Delete($inputDir, $true)
    }
}
