[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$NoBackup,
    [switch]$SkipBootstrap
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'Private\SkillManager.ps1')

# 既存の一括同期コマンドは、カタログに登録された全パッケージをInstallします。
# 個別管理と同じ状態判定・バックアップ・マーカー処理を共有するため、挙動の差異を防ぎます。
# MCP パッケージも含まれるため、不足前提（uv / Node / Git 等）の自動導入が走ります。
# 前提導入を避ける場合は -SkipBootstrap を指定するか、Manage-Skills.ps1 で個別選択してください。
$allPackageIds = @(Get-SkillCatalogModel -RepositoryRoot $repositoryRoot | ForEach-Object { $_.Packages } | ForEach-Object { $_.Id })
Invoke-SkillManagerOperation -Action Install -PackageIds $allPackageIds -RepositoryRoot $repositoryRoot -DestinationRoot $DestinationRoot -NoBackup:$NoBackup -SkipBootstrap:$SkipBootstrap
