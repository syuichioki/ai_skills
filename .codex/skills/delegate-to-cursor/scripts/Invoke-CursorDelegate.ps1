[CmdletBinding(DefaultParameterSetName = 'Delegate')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Delegate')]
    [ValidateNotNullOrEmpty()]
    [string]$Workspace,

    [Parameter(Mandatory, ParameterSetName = 'Delegate')]
    [Alias('PlanPath')]
    [ValidateNotNullOrEmpty()]
    [string]$BriefPath,

    [Parameter(ParameterSetName = 'Delegate')]
    [string]$Model = 'composer-2.5',

    [Parameter(ParameterSetName = 'Delegate')]
    [string]$AdditionalInstructions,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$UseWorktree,

    [Parameter(ParameterSetName = 'Delegate')]
    [string]$WorktreeName,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateSet('Auto', 'GitWorktree', 'InPlace')]
    [string]$IsolationMode = 'Auto',

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateRange(1, 86400)]
    [int]$IdleTimeoutSeconds = 180,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$Force,

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$DisableSandbox,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateSet('trusted', 'sandboxed')]
    [string]$PermissionMode = 'trusted',

    [Parameter(ParameterSetName = 'Delegate')]
    [string]$ArtifactRoot = (Join-Path $env:USERPROFILE '.codex\delegations'),

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')]
    [string]$TaskId = ("{0}-{1}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N')),

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$VerboseEvents,

    [Parameter(ParameterSetName = 'Delegate')]
    [ValidateSet('default', 'plan', 'ask')]
    [string]$Mode = 'default',

    [Parameter(ParameterSetName = 'Delegate')]
    [switch]$ProgressTestMode,

    [Parameter(Mandatory, ParameterSetName = 'ListModels')]
    [switch]$ListModels,

    [ValidateNotNullOrEmpty()]
    [string]$CursorCommand = 'agent'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    # Skill配下ではなく公開済みツールを起動し、PowerShellは既存の呼出し互換だけを担当します。
    $skillRoot = Split-Path -Parent $PSScriptRoot
    $codexRoot = Split-Path -Parent (Split-Path -Parent $skillRoot)
    $delegateCli = Join-Path (Split-Path -Parent $codexRoot) '.ai-skills\ai-runner\AiRunner.Cli.exe'
    if (-not (Test-Path -LiteralPath $delegateCli -PathType Leaf)) {
        throw "AiRunner CLI was not found: $delegateCli. Run Copy-CodexSkills.ps1 or Manage-Skills.ps1 to publish the local tools."
    }

    $arguments = [System.Collections.Generic.List[string]]::new()
    if ($ListModels) {
        $arguments.Add('--list-models')
        $arguments.Add('--cursor-command')
        $arguments.Add($CursorCommand)
    }
    else {
        if ($PermissionMode -eq 'sandboxed' -and $DisableSandbox) {
            throw '-DisableSandbox cannot be used with -PermissionMode sandboxed.'
        }

        foreach ($pair in @(
            @('--workspace', $Workspace),
            @('--brief-path', $BriefPath),
            @('--model', $Model),
            @('--artifact-root', $ArtifactRoot),
            @('--task-id', $TaskId),
            @('--mode', $Mode),
            @('--isolation-mode', $IsolationMode),
            @('--idle-timeout-seconds', $IdleTimeoutSeconds),
            @('--cursor-command', $CursorCommand)
        )) {
            $arguments.Add($pair[0])
            $arguments.Add($pair[1])
        }
        if (-not [string]::IsNullOrWhiteSpace($AdditionalInstructions)) {
            $arguments.Add('--additional-instructions')
            $arguments.Add($AdditionalInstructions)
        }
        if ($UseWorktree) { $arguments.Add('--use-worktree') }
        if (-not [string]::IsNullOrWhiteSpace($WorktreeName)) { $arguments.Add('--worktree-name'); $arguments.Add($WorktreeName) }
        # 既定のtrustedは、信頼済みローカルリポジトリでCursorに実装・検証まで完遂させるための完全許可です。
        # 既存の-Force/-DisableSandboxは呼び出し互換のため受け付けますが、trustedでは既定動作と同じです。
        $arguments.Add('--force')
        if ($PermissionMode -eq 'sandboxed') {
            $arguments.Add('--sandbox-enabled')
        }
        else {
            $arguments.Add('--disable-sandbox')
        }
        if ($VerboseEvents) { $arguments.Add('--verbose-events') }
        if ($ProgressTestMode) { $arguments.Add('--progress-test-mode') }
    }

    # stdout/stderrと終了コードをそのまま返すため、Codex Appの統合端末で従来どおり観測できます。
    & $delegateCli @arguments
    exit $LASTEXITCODE
}
catch {
    [Console]::Error.WriteLine(($_ | Out-String).TrimEnd())
    exit 1
}
