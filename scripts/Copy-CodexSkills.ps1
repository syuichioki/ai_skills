[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DestinationRoot = $env:USERPROFILE,

    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'Private\SkillManager.ps1')

# 既存の一括同期コマンドは、カタログに登録された全パッケージをInstallします。
# 個別管理と同じ状態判定・バックアップ・マーカー処理を共有するため、挙動の差異を防ぎます。
$allPackageIds = @(Get-SkillCatalogModel -RepositoryRoot $repositoryRoot | ForEach-Object { $_.Packages } | ForEach-Object { $_.Id })
Invoke-SkillManagerOperation -Action Install -PackageIds $allPackageIds -RepositoryRoot $repositoryRoot -DestinationRoot $DestinationRoot -NoBackup:$NoBackup
