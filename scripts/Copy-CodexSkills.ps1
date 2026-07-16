[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$NoBackup
)

# リポジトリのSkill・Codex/Cursorルール・公開済みツールだけを利用者プロファイルへ同期します。
$scriptDirectory = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDirectory)) {
    # dot-sourcingなどでPSScriptRootが使えない場合も、実行中スクリプトの実体から求めます。
    $scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if ([string]::IsNullOrWhiteSpace($scriptDirectory)) {
    throw 'Copy-CodexSkills.ps1 の配置ディレクトリを特定できません。ファイルとして実行してください。'
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path -Path $scriptDirectory -ChildPath '..'))
. (Join-Path $scriptDirectory 'Private\CursorGuidance.ps1')
$sourceSkill = Join-Path $repositoryRoot '.codex\skills\delegate-to-cursor'
$sourceCodexGuidance = Join-Path $repositoryRoot '.codex\AGENTS.md'
$sourceCursorGuidance = Join-Path $repositoryRoot '.cursor\AGENTS.md'
$toolSolution = Join-Path $repositoryRoot 'tools\CursorDelegate\CursorDelegate.sln'
$toolCliProject = Join-Path $repositoryRoot 'tools\CursorDelegate\src\CursorDelegate.Cli\CursorDelegate.Cli.csproj'
$toolProgressProject = Join-Path $repositoryRoot 'tools\CursorDelegate\src\CursorDelegate.Progress\CursorDelegate.Progress.csproj'
$destinationSkillRoot = Join-Path $DestinationRoot '.codex\skills'
$destinationSkill = Join-Path $destinationSkillRoot 'delegate-to-cursor'
$destinationCodexGuidance = Join-Path $DestinationRoot '.codex\AGENTS.md'
$destinationCursorGuidance = Join-Path $DestinationRoot '.cursor\AGENTS.md'
$destinationTool = Join-Path $DestinationRoot '.codex\tools\cursor-delegate'

foreach ($requiredPath in @($sourceSkill, $sourceCodexGuidance, $sourceCursorGuidance, $toolSolution, $toolCliProject, $toolProgressProject)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Required source was not found: $requiredPath"
    }
}
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw 'dotnet SDK 10 is required to publish CursorDelegate. Install the .NET 10 SDK and retry.'
}
if (-not ((& dotnet --list-sdks) -match '^10\.')) {
    throw 'dotnet SDK 10 is required to publish CursorDelegate. Install the .NET 10 SDK and retry.'
}
if (-not ((& dotnet --list-runtimes) -match '^Microsoft\.WindowsDesktop\.App 10\.')) {
    throw '.NET 10 Windows Desktop Runtime is required to run CursorDelegate.Progress. Install it and retry.'
}

$sourceCodexGuidanceContent = [IO.File]::ReadAllText($sourceCodexGuidance)
$destinationCodexGuidanceExists = Test-Path -LiteralPath $destinationCodexGuidance
$existingCodexGuidanceContent = if ($destinationCodexGuidanceExists) { [IO.File]::ReadAllText($destinationCodexGuidance) } else { '' }
$codexGuidanceMerge = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $sourceCodexGuidanceContent -ExistingContent $existingCodexGuidanceContent -DestinationExists $destinationCodexGuidanceExists

$sourceCursorGuidanceContent = [IO.File]::ReadAllText($sourceCursorGuidance)
$destinationCursorGuidanceExists = Test-Path -LiteralPath $destinationCursorGuidance
$existingCursorGuidanceContent = if ($destinationCursorGuidanceExists) { [IO.File]::ReadAllText($destinationCursorGuidance) } else { '' }
$cursorGuidanceMerge = Get-CursorGuidanceMergeResult -SourceContent $sourceCursorGuidanceContent -ExistingContent $existingCursorGuidanceContent -DestinationExists $destinationCursorGuidanceExists

$backupRoot = Join-Path $DestinationRoot ('.codex\backups\ai_skills\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$stagingRoot = Join-Path ([IO.Path]::GetTempPath()) ('cursor-delegate-publish-' + [guid]::NewGuid().ToString('N'))

function Backup-ExistingItem {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$RelativeBackupPath
    )

    if ($NoBackup -or -not (Test-Path -LiteralPath $SourcePath)) {
        return
    }

    $backupPath = Join-Path $backupRoot $RelativeBackupPath
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $backupPath) | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination $backupPath -Recurse -Force
}

if ($PSCmdlet.ShouldProcess($DestinationRoot, 'Publish and copy Codex delegate-to-cursor Skill, Codex/Cursor guidance, and progress viewer')) {
    try {
        # 先に一時領域へ公開し、ビルド失敗時に既存のローカルツールを壊しません。
        New-Item -ItemType Directory -Force -Path $stagingRoot | Out-Null
        & dotnet publish $toolCliProject -c Release -r win-x64 --self-contained false -o $stagingRoot --nologo
        if ($LASTEXITCODE -ne 0) { throw "CursorDelegate CLI publish failed with exit code $LASTEXITCODE." }
        & dotnet publish $toolProgressProject -c Release -r win-x64 --self-contained false -o $stagingRoot --nologo
        if ($LASTEXITCODE -ne 0) { throw "CursorDelegate Progress publish failed with exit code $LASTEXITCODE." }

        # 置換前に対象だけをバックアップし、他の個人SkillやCursor設定には触れません。
        Backup-ExistingItem -SourcePath $destinationSkill -RelativeBackupPath '.codex\skills\delegate-to-cursor'
        if ($codexGuidanceMerge.Action -ne 'Skip') {
            Backup-ExistingItem -SourcePath $destinationCodexGuidance -RelativeBackupPath '.codex\AGENTS.md'
        }
        if ($cursorGuidanceMerge.Action -ne 'Skip') {
            Backup-ExistingItem -SourcePath $destinationCursorGuidance -RelativeBackupPath '.cursor\AGENTS.md'
        }
        Backup-ExistingItem -SourcePath $destinationTool -RelativeBackupPath '.codex\tools\cursor-delegate'

        New-Item -ItemType Directory -Force -Path $destinationSkillRoot | Out-Null
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destinationCodexGuidance) | Out-Null
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destinationCursorGuidance) | Out-Null
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destinationTool) | Out-Null
        if (Test-Path -LiteralPath $destinationSkill) { Remove-Item -LiteralPath $destinationSkill -Recurse -Force }
        if (Test-Path -LiteralPath $destinationTool) { Remove-Item -LiteralPath $destinationTool -Recurse -Force }

        Copy-Item -LiteralPath $sourceSkill -Destination $destinationSkill -Recurse -Force
        if ($codexGuidanceMerge.Action -ne 'Skip') {
            [IO.File]::WriteAllText($destinationCodexGuidance, $codexGuidanceMerge.Content, [Text.UTF8Encoding]::new($false))
        }
        if ($cursorGuidanceMerge.Action -ne 'Skip') {
            [IO.File]::WriteAllText($destinationCursorGuidance, $cursorGuidanceMerge.Content, [Text.UTF8Encoding]::new($false))
        }
        Copy-Item -LiteralPath $stagingRoot -Destination $destinationTool -Recurse -Force

        if (-not $NoBackup) { Write-Host "Backup created: $backupRoot" }
        Write-Host "Codex Skill copied: $destinationSkill"
        if ($codexGuidanceMerge.Action -eq 'Skip') {
            Write-Host "Codex guidance already exists and was preserved: $destinationCodexGuidance"
        }
        else {
            Write-Host "Codex cursor delegation guidance $($codexGuidanceMerge.Action.ToLowerInvariant()): $destinationCodexGuidance"
        }
        if ($cursorGuidanceMerge.Action -eq 'Skip') {
            Write-Host "Cursor guidance already exists and was preserved: $destinationCursorGuidance"
        }
        else {
            Write-Host "Cursor delegation guidance $($cursorGuidanceMerge.Action.ToLowerInvariant()): $destinationCursorGuidance"
        }
        Write-Host "Cursor delegate tools copied: $destinationTool"
    }
    finally {
        # 公開物は一時領域だけに置き、例外時も次回同期へ影響させません。
        if (Test-Path -LiteralPath $stagingRoot) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force }
    }
}
