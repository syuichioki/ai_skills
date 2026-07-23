$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..'))
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Skill catalog and state inspection' {
    BeforeAll {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
    }

    It 'Codex/Cursorの利用者向けSkillを列挙できる' {
        @($catalog.Packages).Count | Should Be 9
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'codex.wpf-app-design') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'cursor.wpf-polish') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'mcp.serena') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'mcp.context-mode') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'mcp.context7') | Should Be $true
        (@($catalog.Packages | ForEach-Object { $_.Id }) -contains 'mcp.codegraph') | Should Be $true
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

    It '共通AGENTSガイダンスをCodexとCursorの両方へ反映する' {
        $destinationRoot = Join-Path $TestDrive 'common-guidance'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup

        foreach ($relativePath in @('.codex\AGENTS.md', '.cursor\AGENTS.md')) {
            $agentsPath = Join-Path $destinationRoot $relativePath
            Select-String -LiteralPath $agentsPath -Pattern 'AI_SKILLS_COMMON_GUIDANCE_START' -Quiet | Should Be $true
            Select-String -LiteralPath $agentsPath -Pattern 'Write user-facing answers, work reports, and review results in Japanese\.' -Quiet | Should Be $true
        }
    }

    It '共通AGENTSガイダンスを共有依存として保持し、最後の関連Skillで削除する' {
        $destinationRoot = Join-Path $TestDrive 'common-shared'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena', 'mcp.context7') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap

        foreach ($relativePath in @('.codex\AGENTS.md', '.cursor\AGENTS.md')) {
            Select-String -LiteralPath (Join-Path $destinationRoot $relativePath) -Pattern 'AI_SKILLS_COMMON_GUIDANCE_START' -Quiet | Should Be $true
        }

        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.context7') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap
        foreach ($relativePath in @('.codex\AGENTS.md', '.cursor\AGENTS.md')) {
            $agentsPath = Join-Path $destinationRoot $relativePath
            $hasGuidance = (Test-Path -LiteralPath $agentsPath) -and [bool](Select-String -LiteralPath $agentsPath -Pattern 'AI_SKILLS_COMMON_GUIDANCE_START' -Quiet)
            $hasGuidance | Should Be $false
        }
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

Describe 'MCP JsonMerge and TomlTableMerge' {
    It 'JsonMergeは既存キーを保持しつつ管理キーだけupsertする' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $component = $catalog.ComponentById['component.cursor.serena-mcp']
        $destinationRoot = Join-Path $TestDrive 'json-merge'
        $dest = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        Set-Content -LiteralPath $dest -Value (@{ mcpServers = @{ other = @{ command = 'keep-me' } } } | ConvertTo-Json -Depth 5)

        $before = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $before.State | Should Be 'NotInstalled'
        Install-JsonMergeComponent -Component $component -Result $before -RepositoryRoot $repositoryRoot

        $after = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $after.State | Should Be 'Installed'
        $json = Get-Content -Raw -LiteralPath $dest | ConvertFrom-Json
        $json.mcpServers.serena.command | Should Be 'uvx'
        $json.mcpServers.other.command | Should Be 'keep-me'

        Remove-JsonMergeComponent -Component $component -Result $after
        $removed = Get-Content -Raw -LiteralPath $dest | ConvertFrom-Json
        ($removed.mcpServers.PSObject.Properties.Name -contains 'serena') | Should Be $false
        $removed.mcpServers.other.command | Should Be 'keep-me'
    }

    It 'TomlTableMergeは既存テーブルを保持しつつ管理テーブルだけupsertする' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $component = $catalog.ComponentById['component.codex.serena-mcp']
        $destinationRoot = Join-Path $TestDrive 'toml-merge'
        $dest = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        Set-Content -LiteralPath $dest -Value @"
oss_provider = `"ollama`"

[mcp_servers.node_repl]
command = `"keep-me`"
"@

        $before = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $before.State | Should Be 'NotInstalled'
        Install-TomlTableMergeComponent -Component $component -Result $before -RepositoryRoot $repositoryRoot

        $after = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $after.State | Should Be 'Installed'
        $text = Get-Content -Raw -LiteralPath $dest
        $text | Should Match 'mcp_servers\.serena'
        $text | Should Match 'mcp_servers\.node_repl'
        $text | Should Match 'oss_provider'

        Remove-TomlTableMergeComponent -Component $component -Result $after
        $removed = Get-Content -Raw -LiteralPath $dest
        $removed | Should Not Match 'mcp_servers\.serena'
        $removed | Should Match 'mcp_servers\.node_repl'
    }

    It 'TOMLの改行コード差だけでは管理テーブルをChangedと判定しない' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $component = $catalog.ComponentById['component.codex.codegraph-mcp']
        $destinationRoot = Join-Path $TestDrive 'toml-newline-normalization'
        $dest = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null

        $source = Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot $component.Source)
        [IO.File]::WriteAllText($dest, $source.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($false))

        $state = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $state.State | Should Be 'Installed'
    }

    It 'mcp.serenaインストールでguidanceとMCP設定を配置できる' {
        $destinationRoot = Join-Path $TestDrive 'mcp-serena'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap

        Select-String -LiteralPath (Join-Path $destinationRoot '.codex\AGENTS.md') -Pattern 'AI_SKILLS_MCP_SERENA_START' -Quiet | Should Be $true
        Select-String -LiteralPath (Join-Path $destinationRoot '.cursor\AGENTS.md') -Pattern 'AI_SKILLS_MCP_SERENA_START' -Quiet | Should Be $true
        Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\serena\SKILL.md') | Should Be $true
        $cursorMcp = Get-Content -Raw -LiteralPath (Join-Path $destinationRoot '.cursor\mcp.json') | ConvertFrom-Json
        $cursorMcp.mcpServers.serena.command | Should Be 'uvx'
        (Get-Content -Raw -LiteralPath (Join-Path $destinationRoot '.codex\config.toml')) | Should Match 'mcp_servers\.serena'
    }

    It 'HooksByCommandのJsonMergeでmanaged hookだけを追加し、既存hookは保持できる' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $component = $catalog.ComponentById['component.cursor.context-mode-hooks']
        $destinationRoot = Join-Path $TestDrive 'hooks-merge'
        $dest = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        Set-Content -LiteralPath $dest -Value (@{ version = 1; hooks = @{ preToolUse = @(@{ command = 'keep-me' }) } } | ConvertTo-Json -Depth 10)

        $before = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $before.State | Should Be 'NotInstalled'
        Install-JsonMergeComponent -Component $component -Result $before -RepositoryRoot $repositoryRoot

        $after = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $after.State | Should Be 'Installed'
        $json = Get-Content -Raw -LiteralPath $dest | ConvertFrom-Json
        (@($json.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'keep-me') | Should Be $true
        (@($json.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'context-mode hook cursor pretooluse') | Should Be $true
    }

    It 'CodexのHooksByCommand JsonMergeでmanaged hookを検出して追加できる' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $component = $catalog.ComponentById['component.codex.context-mode-hooks']
        $destinationRoot = Join-Path $TestDrive 'codex-hooks-merge'
        $dest = Join-Path $destinationRoot $component.Destination
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        Set-Content -LiteralPath $dest -Value (@{ hooks = @{} } | ConvertTo-Json -Depth 10)

        $before = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $before.State | Should Be 'NotInstalled'
        Install-JsonMergeComponent -Component $component -Result $before -RepositoryRoot $repositoryRoot

        $after = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        $after.State | Should Be 'Installed'
        $json = Get-Content -Raw -LiteralPath $dest | ConvertFrom-Json
        (@($json.hooks.PreToolUse[0].hooks | ForEach-Object { $_.command }) -contains 'context-mode hook codex pretooluse') | Should Be $true
    }
}

Describe 'Prerequisite bootstrap planning' {
    It '利用可能なコマンドは導入計画から除外する' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds @('mcp.serena') -Catalog $catalog)
        ($prereqs.Count -gt 0) | Should Be $true
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        $plan.Count | Should Be 0
    }

    It '不足前提の導入手段を組み立てる' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds @('mcp.serena', 'mcp.context-mode') -Catalog $catalog)
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $false }
        $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        ($plan.Count -gt 0) | Should Be $true
        ($plan | Where-Object { $_.Id -eq 'uv' }).Method | Should Match 'winget'
        ($plan | Where-Object { $_.Id -eq 'context-mode' }).Method | Should Match 'npm'
    }

    It 'SkipBootstrap時に不足前提があると失敗する' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $false }
        $threw = $false
        try {
            Ensure-SkillPrerequisites -PackageIds @('mcp.serena') -Catalog $catalog -SkipBootstrap
        }
        catch {
            $threw = $true
        }
        $threw | Should Be $true
    }

    It 'Prerequisites無しパッケージでも導入計画を空で取得できる' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds @('codex.delegate-to-cursor') -Catalog $catalog)
        $prereqs.Count | Should Be 0
        $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        $plan.Count | Should Be 0
        $nullPlan = @(Get-PrerequisiteInstallPlan -Prerequisites $null)
        $nullPlan.Count | Should Be 0
    }
}
