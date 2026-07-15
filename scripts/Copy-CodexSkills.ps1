[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# リポジトリに保存した委譲SkillとCursorルールだけを、利用者プロファイルへ同期します。
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$sourceSkill = Join-Path $repositoryRoot '.codex\skills\delegate-to-cursor'
$sourceCursorGuidance = Join-Path $repositoryRoot '.cursor\AGENTS.md'
$destinationSkillRoot = Join-Path $DestinationRoot '.codex\skills'
$destinationSkill = Join-Path $destinationSkillRoot 'delegate-to-cursor'
$destinationCursorGuidance = Join-Path $DestinationRoot '.cursor\AGENTS.md'

if (-not (Test-Path -LiteralPath $sourceSkill -PathType Container)) {
    throw "Skill source was not found: $sourceSkill"
}
if (-not (Test-Path -LiteralPath $sourceCursorGuidance -PathType Leaf)) {
    throw "Cursor guidance source was not found: $sourceCursorGuidance"
}

$backupRoot = Join-Path $DestinationRoot ('.codex\backups\ai_skills\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Backup-ExistingItem {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$RelativeBackupPath
    )

    if ($NoBackup -or -not (Test-Path -LiteralPath $SourcePath)) {
        return
    }

    $backupPath = Join-Path $backupRoot $RelativeBackupPath
    $backupParent = Split-Path -Parent $backupPath
    New-Item -ItemType Directory -Force -Path $backupParent | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination $backupPath -Recurse -Force
}

if ($PSCmdlet.ShouldProcess($DestinationRoot, 'Copy Codex delegate-to-cursor Skill and Cursor guidance')) {
    # 置換前に対象だけをバックアップし、他の個人SkillやCursor設定には触れません。
    Backup-ExistingItem -SourcePath $destinationSkill -RelativeBackupPath '.codex\skills\delegate-to-cursor'
    Backup-ExistingItem -SourcePath $destinationCursorGuidance -RelativeBackupPath '.cursor\AGENTS.md'

    New-Item -ItemType Directory -Force -Path $destinationSkillRoot | Out-Null
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destinationCursorGuidance) | Out-Null
    if (Test-Path -LiteralPath $destinationSkill) {
        Remove-Item -LiteralPath $destinationSkill -Recurse -Force
    }

    Copy-Item -LiteralPath $sourceSkill -Destination $destinationSkill -Recurse -Force
    Copy-Item -LiteralPath $sourceCursorGuidance -Destination $destinationCursorGuidance -Force

    if (-not $NoBackup) {
        Write-Host "Backup created: $backupRoot"
    }
    Write-Host "Codex Skill copied: $destinationSkill"
    Write-Host "Cursor guidance copied: $destinationCursorGuidance"
}
