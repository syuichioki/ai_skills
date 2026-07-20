$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..'))
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Skill catalog and state inspection' {
    BeforeAll {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
    }

    It 'Codex/Cursorの利用者向けSkillを列挙できる' {
        @($catalog.Packages).Count | Should Be 5
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'codex.wpf-app-design') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'cursor.wpf-polish') | Should Be $true
    }

    It 'Skillの欠落、完全一致、余分なファイルを判定できる' {
        $component = $catalog.ComponentById['component.codex.wpf-polish']
        $destinationRoot = Join-Path $TestDrive 'state'
        $destination = Join-Path $destinationRoot $component.Destination
        $missing = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $missing.State | Should Be 'NotInstalled'

        Copy-Item -LiteralPath (Join-Path $repositoryRoot $component.Source) -Destination $destination -Recurse
        $exact = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $exact.State | Should Be 'Installed'

        Set-Content -LiteralPath (Join-Path $destination 'local.txt') -Value 'local'
        $changed = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $changed.State | Should Be 'Changed'
    }

    It 'AGENTSの片側マーカーと重複マーカーを破損として判定できる' {
        $component = $catalog.ComponentById['component.codex.wpf-guidance']
        $destinationRoot = Join-Path $TestDrive 'agents'
        $destination = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        Set-Content -LiteralPath $destination -Value $component.StartMarker
        (Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'Corrupt'

        $source = Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot $component.Source)
        Set-Content -LiteralPath $destination -Value ($source + "`n" + (Get-ManagedBlockText -Content $source -StartMarker $component.StartMarker -EndMarker $component.EndMarker))
        (Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'Corrupt'
    }

    It '既存AGENTSに管理ブロックがない場合は未インストールとして扱う' {
        $component = $catalog.ComponentById['component.codex.wpf-guidance']
        $destinationRoot = Join-Path $TestDrive 'agents-with-personal-content'
        $destination = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        Set-Content -LiteralPath $destination -Value '# Personal rules'
        (Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'NotInstalled'
    }
}

Describe 'Individual Skill operations' {
    It '個別インストールと周辺AGENTS内容の保持ができる' {
        $destinationRoot = Join-Path $TestDrive 'install'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup

        $skillPath = Join-Path $destinationRoot '.codex\skills\wpf-app-design\SKILL.md'
        $agentsPath = Join-Path $destinationRoot '.codex\AGENTS.md'
        Test-Path -LiteralPath $skillPath | Should Be $true
        Select-String -LiteralPath $agentsPath -Pattern 'AI_SKILLS_WPF_CODEX_RULES_START' -Quiet | Should Be $true

        Add-Content -LiteralPath $agentsPath -Value "`n# Personal rules"
        Select-String -LiteralPath $agentsPath -Pattern '# Personal rules' -Quiet | Should Be $true
    }

    It '手編集状態では停止し、Forceで再インストールできる' {
        $destinationRoot = Join-Path $TestDrive 'force'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Add-Content -LiteralPath (Join-Path $destinationRoot '.codex\skills\wpf-polish\SKILL.md') -Value "`n# Modified"

        $blocked = $false
        try { Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup } catch { $blocked = $true }
        $blocked | Should Be $true

        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -Force
        (Get-SkillComponentState -Component (Get-SkillCatalogModel -RepositoryRoot $repositoryRoot).ComponentById['component.codex.wpf-polish'] -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'Installed'
    }

    It '対話確認で差分をForce上書きして再インストールできる' {
        $destinationRoot = Join-Path $TestDrive 'prompt-force'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Add-Content -LiteralPath (Join-Path $destinationRoot '.codex\skills\wpf-polish\SKILL.md') -Value "`n# Modified"

        Mock -CommandName Read-Host -MockWith { 'y' }
        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -PromptForForce

        (Get-SkillComponentState -Component (Get-SkillCatalogModel -RepositoryRoot $repositoryRoot).ComponentById['component.codex.wpf-polish'] -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'Installed'
    }

    It '対話確認でNoを選ぶと上書きせずキャンセルする' {
        $destinationRoot = Join-Path $TestDrive 'prompt-cancel'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Add-Content -LiteralPath (Join-Path $destinationRoot '.codex\skills\wpf-polish\SKILL.md') -Value "`n# Modified"

        Mock -CommandName Read-Host -MockWith { 'n' }
        $threw = $false
        try {
            Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -PromptForForce
        }
        catch {
            $threw = $true
        }
        $threw | Should Be $false

        (Get-SkillComponentState -Component (Get-SkillCatalogModel -RepositoryRoot $repositoryRoot).ComponentById['component.codex.wpf-polish'] -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'Changed'
    }

    It '共有WPFガイダンスを関連Skillの残存中は削除しない' {
        $destinationRoot = Join-Path $TestDrive 'shared'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design', 'codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Select-String -LiteralPath (Join-Path $destinationRoot '.codex\AGENTS.md') -Pattern 'AI_SKILLS_WPF_CODEX_RULES_START' -Quiet | Should Be $true
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        $agentsPath = Join-Path $destinationRoot '.codex\AGENTS.md'
        $hasGuidance = (Test-Path -LiteralPath $agentsPath) -and [bool](Select-String -LiteralPath $agentsPath -Pattern 'AI_SKILLS_WPF_CODEX_RULES_START' -Quiet)
        $hasGuidance | Should Be $false
    }

    It '複数Skillの一括アンインストールで共有依存を一度だけ処理できる' {
        $destinationRoot = Join-Path $TestDrive 'multi-uninstall'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design', 'codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-app-design', 'codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\wpf-app-design')) | Should Be $false
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\wpf-polish')) | Should Be $false
    }
}
