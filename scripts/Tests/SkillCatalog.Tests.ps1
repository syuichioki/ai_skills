$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Skill catalog loading' {
    It 'keeps the package index complete and unique' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        @($index.Packages).Count | Should Be 11
        @($index.Packages | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 11
        $index.PackageById.ContainsKey('mcp.serena') | Should Be $true
    }

    It 'loads the complete catalog with the original component count' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        @($catalog.Packages).Count | Should Be 11
        @($catalog.Components).Count | Should Be 45
        @($catalog.Components | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 45
    }

    It 'models the visual-check packages as optional children of wpf-polish' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        $codex = $index.PackageById['codex.wpf-polish.visual-check']
        $cursor = $index.PackageById['cursor.wpf-polish.visual-check']

        $codex.ParentPackageId | Should Be 'codex.wpf-polish'
        $codex.Optional | Should Be $true
        @($codex.RequiresPackages) | Should Be @('codex.wpf-polish')
        $cursor.ParentPackageId | Should Be 'cursor.wpf-polish'
        $cursor.Optional | Should Be $true
        @($cursor.RequiresPackages) | Should Be @('cursor.wpf-polish')
    }

    It 'resolves visual-check installation parent before the add-on' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -PackageIds @('codex.wpf-polish.visual-check')
        $plan = @(Get-SkillPackageInstallPlan -PackageIds @('codex.wpf-polish.visual-check') -Catalog $catalog -RepositoryRoot $repositoryRoot)

        $plan | Should Be @('codex.wpf-polish', 'codex.wpf-polish.visual-check')
    }

    It 'renders visual-check packages as indented child rows and applies selection dependencies' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-catalog-test-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $destinationRoot | Out-Null
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $selected = [Collections.Generic.HashSet[string]]::new()
            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SelectedIds @($selected))
            $parentIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish')
            $childIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish.visual-check')

            $childIndex | Should Be ($parentIndex + 1)
            $rows[$childIndex].Depth | Should Be 1
            $rows[$childIndex].ParentPackageId | Should Be 'codex.wpf-polish'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $childIndex -Selected $selected -Select $true)
            $selected.Contains('codex.wpf-polish') | Should Be $true
            $selected.Contains('codex.wpf-polish.visual-check') | Should Be $true

            $change = Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Selected $selected -Select $false
            $selected.Count | Should Be 0
            [string]::IsNullOrWhiteSpace($change.Message) | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'blocks parent uninstall while the visual-check add-on remains installed' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-uninstall-test-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish.visual-check') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            $threw = $false
            $message = $null
            try {
                Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
            }
            catch {
                $threw = $true
                $message = $_.Exception.Message
            }

            $threw | Should Be $true
            $message | Should Match 'still installed'
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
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
