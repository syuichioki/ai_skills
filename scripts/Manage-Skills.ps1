[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Install', 'Reinstall', 'Uninstall')]
    [string]$Action,

    [string[]]$SkillId,

    [AllowEmptyString()]
    [ValidateSet('Codex', 'Cursor', 'Antigravity')]
    [string]$Target,

    [ValidateSet('Codex', 'Cursor', 'Antigravity')]
    [string]$Reviewer,

    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$NonInteractive,
    [switch]$Force,
    [switch]$NoBackup,
    [switch]$SkipBootstrap,
    [switch]$CloseRunningApps,
    [switch]$SkipCloseApps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'Private\SkillManager.ps1')

$skillIds = @()
if ($null -ne $SkillId) {
    $skillIds = @($SkillId)
}

if (-not $NonInteractive -and [string]::IsNullOrWhiteSpace($Action) -and $skillIds.Count -eq 0 -and -not $Reviewer) {
    Invoke-SkillManagerInteractive -RepositoryRoot $repositoryRoot -DestinationRoot $DestinationRoot -Target $Target -Force:$Force -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps
    return
}

if ([string]::IsNullOrWhiteSpace($Action)) {
    throw '-Action is required when -SkillId or -NonInteractive is specified.'
}
if ($skillIds.Count -eq 0) {
    throw '-SkillId is required for non-interactive operation.'
}

Invoke-SkillManagerOperation -Action $Action -PackageIds $skillIds -RepositoryRoot $repositoryRoot -DestinationRoot $DestinationRoot -Target $Target -Reviewer $Reviewer -Force:$Force -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap -NonInteractive:$NonInteractive -CloseRunningApps:$CloseRunningApps -SkipCloseApps:$SkipCloseApps
