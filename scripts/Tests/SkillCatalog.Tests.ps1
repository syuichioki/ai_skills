$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Skill catalog loading' {
    It 'keeps the package index complete and unique' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        @($index.Packages).Count | Should Be 9
        @($index.Packages | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 9
        $index.PackageById.ContainsKey('mcp.serena') | Should Be $true
    }

    It 'loads the complete catalog with the original component count' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        @($catalog.Packages).Count | Should Be 9
        @($catalog.Components).Count | Should Be 41
        @($catalog.Components | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 41
    }

    It 'loads only the selected package and required shared components' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -PackageIds @('mcp.serena')
        @($catalog.LoadedPackageIds).Count | Should Be 1
        $catalog.LoadedPackageIds[0] | Should Be 'mcp.serena'
        $catalog.ComponentById.ContainsKey('component.codex.serena-mcp') | Should Be $true
        $catalog.ComponentById.ContainsKey('component.codex.wpf-guidance') | Should Be $false
    }

    It 'rejects unknown package IDs' {
        $threw = $false
        try { Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -PackageIds @('mcp.not-found') } catch { $threw = $true }
        $threw | Should Be $true
    }
}
