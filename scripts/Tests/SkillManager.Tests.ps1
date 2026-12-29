$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

function Get-McpGuidanceBlock {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$McpName
    )

    $content = Get-Content -Raw -LiteralPath $Path
    $start = "<!-- AI_SKILLS_MCP_${McpName}_START -->"
    $end = "<!-- AI_SKILLS_MCP_${McpName}_END -->"
    return Get-ManagedBlockText -Content $content -StartMarker $start -EndMarker $end
}

Describe 'Skill catalog and state inspection' {
    BeforeAll {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
    }

    It '配布対象のSkillとMCPをIDで列挙できる' {
        $packageIds = @($catalog.Packages | ForEach-Object { $_.Id })
        foreach ($expectedId in @(
            'ai.peer-review'
            'codex.modern-web-guidance'
            'codex.wpf-app-design'
            'codex.wpf-polish'
            'codex.wpf-polish.visual-check'
            'cursor.wpf-app-design'
            'cursor.wpf-polish'
            'cursor.wpf-polish.visual-check'
            'mcp.serena'
            'mcp.context-mode'
            'mcp.context7'
            'mcp.codegraph'
            'mcp.browser-reader'
        )) {
            ($packageIds -contains $expectedId) | Should Be $true
        }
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

    It 'wpf-app-designのアンインストールで空のサブフォルダーまで削除する' {
        $destinationRoot = Join-Path $TestDrive 'skill-uninstall'
        $skillPath = Join-Path $destinationRoot '.codex\skills\wpf-app-design'
        $source = Join-Path $repositoryRoot '.codex\skills\wpf-app-design'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $skillPath) | Out-Null
        Copy-Item -LiteralPath $source -Destination $skillPath -Recurse
        New-Item -ItemType Directory -Path (Join-Path $skillPath 'scripts\empty\nested') -Force | Out-Null

        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup

        (Test-Path -LiteralPath $skillPath) | Should Be $false
    }

    It '再アンインストールで空フォルダーを削除しユーザー追加ファイルを保持する' {
        $destinationRoot = Join-Path $TestDrive 'skill-uninstall-retry'
        $skillPath = Join-Path $destinationRoot '.codex\skills\wpf-app-design'
        $localFile = Join-Path $skillPath 'tests\local.txt'
        New-Item -ItemType Directory -Force -Path (Join-Path $skillPath 'scripts\empty'), (Split-Path -Parent $localFile) | Out-Null
        Set-Content -LiteralPath $localFile -Value 'keep this file'

        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -Force -NoBackup

        (Test-Path -LiteralPath (Join-Path $skillPath 'scripts')) | Should Be $false
        (Get-Content -LiteralPath $localFile) | Should Be 'keep this file'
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

Describe 'Skill operation transaction rollback' {
    It '途中失敗時に既存パスを復元し、新規パスを削除する' {
        $destinationRoot = Join-Path $TestDrive 'transaction-rollback'
        $existingAgentsPath = Join-Path $destinationRoot '.codex\AGENTS.md'
        $newAgentsPath = Join-Path $destinationRoot '.cursor\AGENTS.md'
        $originalContent = '# Personal rules' + [Environment]::NewLine
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $existingAgentsPath) | Out-Null
        [IO.File]::WriteAllText($existingAgentsPath, $originalContent, [Text.UTF8Encoding]::new($false))

        $script:transactionTestCallCount = 0
        Mock -CommandName Install-SkillComponentContent -MockWith {
            $script:transactionTestCallCount++
            if ($script:transactionTestCallCount -eq 1) {
                [IO.File]::WriteAllText($Result.Path, 'changed', [Text.UTF8Encoding]::new($false))
                return
            }
            if ($script:transactionTestCallCount -eq 2) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Result.Path) | Out-Null
                [IO.File]::WriteAllText($Result.Path, 'new content', [Text.UTF8Encoding]::new($false))
                return
            }
            throw 'simulated component failure'
        }

        $threw = $false
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
        }
        catch {
            $threw = $true
        }

        $threw | Should Be $true
        [IO.File]::ReadAllText($existingAgentsPath) | Should Be $originalContent
        (Test-Path -LiteralPath $newAgentsPath) | Should Be $false
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\backups\ai_skills')) | Should Be $true
    }

    It 'Json/Tomlマージの途中失敗をNoBackupでも復元する' {
        $destinationRoot = Join-Path $TestDrive 'transaction-merge-rollback'
        $jsonPath = Join-Path $destinationRoot '.cursor\mcp.json'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        $originalJson = (@{ mcpServers = @{ other = @{ command = 'keep-me' } } } | ConvertTo-Json -Depth 6) + [Environment]::NewLine
        $originalToml = 'oss_provider = "keep"' + [Environment]::NewLine + [Environment]::NewLine + '[mcp_servers.other]' + [Environment]::NewLine + 'command = "keep-me"' + [Environment]::NewLine
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $jsonPath) | Out-Null
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        [IO.File]::WriteAllText($jsonPath, $originalJson, [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($tomlPath, $originalToml, [Text.UTF8Encoding]::new($false))

        Mock -CommandName Install-TomlTableMergeComponent -MockWith {
            [IO.File]::WriteAllText($Result.Path, 'partially changed', [Text.UTF8Encoding]::new($false))
            throw 'simulated TOML merge failure'
        }

        $threw = $false
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap
        }
        catch {
            $threw = $true
        }

        $threw | Should Be $true
        [IO.File]::ReadAllText($jsonPath) | Should Be $originalJson
        [IO.File]::ReadAllText($tomlPath) | Should Be $originalToml
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\backups\ai_skills')) | Should Be $false
        (Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\serena')) | Should Be $false
    }

    It 'WhatIfでは配布先とバックアップを変更しない' {
        $destinationRoot = Join-Path $TestDrive 'transaction-whatif'

        Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-app-design') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -WhatIf

        (Test-Path -LiteralPath $destinationRoot) | Should Be $false
    }
}

Describe 'MCP JsonMerge and TomlTableMerge' {
    It 'JSON変換で空・1件・複数件・ネストした配列を保持する' {
        $document = ConvertFrom-JsonHashtable -Json '{"empty":[],"single":["one"],"multiple":["one","two"],"nested":[{"hooks":[{"command":"run"}]}]}'

        ($document['empty'] -is [System.Array]) | Should Be $true
        @($document['empty']).Count | Should Be 0
        ($document['single'] -is [System.Array]) | Should Be $true
        @($document['single']).Count | Should Be 1
        ($document['multiple'] -is [System.Array]) | Should Be $true
        @($document['multiple']).Count | Should Be 2
        ($document['nested'] -is [System.Array]) | Should Be $true
        ($document['nested'][0]['hooks'] -is [System.Array]) | Should Be $true

        $roundTrip = ConvertTo-PrettyJson -InputObject $document | ConvertFrom-Json
        ($roundTrip.empty -is [System.Array]) | Should Be $true
        ($roundTrip.single -is [System.Array]) | Should Be $true
        ($roundTrip.nested[0].hooks -is [System.Array]) | Should Be $true
    }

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
        $cursorMcp.mcpServers.serena.timeout | Should Be 90
        (@($cursorMcp.mcpServers.serena.args)[0]) | Should Be '--python'
        (@($cursorMcp.mcpServers.serena.args)[1]) | Should Be '3.13'
        $codexMcp = Get-Content -Raw -LiteralPath (Join-Path $destinationRoot '.codex\config.toml')
        $codexMcp | Should Match 'mcp_servers\.serena'
        $codexMcp | Should Match 'startup_timeout_sec\s*=\s*90'
        $codexMcp | Should Match '--python'
        $codexMcp | Should Match '3\.13'
        $codexMcp | Should Match '--project-from-cwd'
        $codexMcp | Should Match '--open-web-dashboard'
        $codexMcp | Should Match 'false'
        $cursorArgs = @($cursorMcp.mcpServers.serena.args)
        ($cursorArgs -contains '--project-from-cwd') | Should Be $true
        $cursorArgs[[array]::IndexOf($cursorArgs, '--context') + 1] | Should Be 'claude-code'
        $cursorArgs[[array]::IndexOf($cursorArgs, '--open-web-dashboard') + 1] | Should Be 'false'
        ($cursorArgs -contains '${workspaceFolder}') | Should Be $false

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -NoBackup -SkipBootstrap
        $antigravityMcp = Get-Content -Raw -LiteralPath (Join-Path $destinationRoot '.gemini\config\mcp_config.json') | ConvertFrom-Json
        $antigravityArgs = @($antigravityMcp.mcpServers.serena.args)
        $contextIndex = [array]::IndexOf($antigravityArgs, '--context')
        ($contextIndex -ge 0) | Should Be $true
        $antigravityArgs[$contextIndex + 1] | Should Be 'antigravity'
    }

    It '4つのMCP接続設定をJSON/TOMLへ個別に挿入・削除できる' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot
        foreach ($mcpName in @('serena', 'context-mode', 'context7', 'codegraph')) {
            $jsonComponent = $catalog.ComponentById["component.cursor.$mcpName-mcp"]
            $jsonRoot = Join-Path $TestDrive "mcp-json-$($mcpName.Replace('-', '_'))"
            $jsonPath = Join-Path $jsonRoot $jsonComponent.Destination
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $jsonPath) | Out-Null
            Set-Content -LiteralPath $jsonPath -Value (@{ mcpServers = @{ other = @{ command = 'keep-me' } } } | ConvertTo-Json -Depth 6)

            $jsonBefore = Get-SkillComponentState -Component $jsonComponent -RepositoryRoot $repositoryRoot -DestinationRoot $jsonRoot
            Install-JsonMergeComponent -Component $jsonComponent -Result $jsonBefore -RepositoryRoot $repositoryRoot
            $jsonAfter = Get-SkillComponentState -Component $jsonComponent -RepositoryRoot $repositoryRoot -DestinationRoot $jsonRoot
            $jsonAfter.State | Should Be 'Installed'
            $json = Get-Content -Raw -LiteralPath $jsonPath | ConvertFrom-Json
            ($json.mcpServers.PSObject.Properties.Name -contains $mcpName) | Should Be $true
            $json.mcpServers.other.command | Should Be 'keep-me'
            Remove-JsonMergeComponent -Component $jsonComponent -Result $jsonAfter
            $jsonRemoved = Get-Content -Raw -LiteralPath $jsonPath | ConvertFrom-Json
            ($jsonRemoved.mcpServers.PSObject.Properties.Name -contains $mcpName) | Should Be $false
            $jsonRemoved.mcpServers.other.command | Should Be 'keep-me'

            $tomlComponent = $catalog.ComponentById["component.codex.$mcpName-mcp"]
            $tomlRoot = Join-Path $TestDrive "mcp-toml-$($mcpName.Replace('-', '_'))"
            $tomlPath = Join-Path $tomlRoot $tomlComponent.Destination
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
            Set-Content -LiteralPath $tomlPath -Value @"
oss_provider = "keep"

[mcp_servers.other]
command = "keep-me"
"@

            $tomlBefore = Get-SkillComponentState -Component $tomlComponent -RepositoryRoot $repositoryRoot -DestinationRoot $tomlRoot
            Install-TomlTableMergeComponent -Component $tomlComponent -Result $tomlBefore -RepositoryRoot $repositoryRoot
            $tomlAfter = Get-SkillComponentState -Component $tomlComponent -RepositoryRoot $repositoryRoot -DestinationRoot $tomlRoot
            $tomlAfter.State | Should Be 'Installed'
            $toml = Get-Content -Raw -LiteralPath $tomlPath
            $toml | Should Match "mcp_servers\.$([regex]::Escape($mcpName))"
            $toml | Should Match 'mcp_servers\.other'
            $toml | Should Match 'oss_provider'
            Remove-TomlTableMergeComponent -Component $tomlComponent -Result $tomlAfter
            $tomlRemoved = Get-Content -Raw -LiteralPath $tomlPath
            $tomlRemoved | Should Not Match "mcp_servers\.$([regex]::Escape($mcpName))"
            $tomlRemoved | Should Match 'mcp_servers\.other'
            $tomlRemoved | Should Match 'oss_provider'
        }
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
        ($json.hooks.PreToolUse -is [System.Array]) | Should Be $true
        ($json.hooks.PreToolUse[0].hooks -is [System.Array]) | Should Be $true
        (@($json.hooks.PreToolUse[0].hooks | ForEach-Object { $_.command }) -contains 'context-mode hook --agent codex') | Should Be $true
    }
}

Describe 'MCP responsibility separation' {
    It 'AGENTS blocks keep tool procedures in skills and allow CodeGraph index guidance' {
        $forbiddenByMcp = @{
            SERENA = @('serena project index', 'activate_project', 'get_current_config', 'find_symbol')
            CONTEXT_MODE = @('ctx_execute', 'ctx_batch_execute', 'ctx_execute_file', 'ctx_search', 'ctx_index')
            CONTEXT7 = @('CONTEXT7_API_KEY', 'resolve-library-id', 'query-docs')
            CODEGRAPH = @('codegraph_explore')
            BROWSER_READER = @('browser_open_url', 'browser_inspect_dom', 'browser_query_elements', 'browser_get_text')
        }

        foreach ($agentsPath in @(
            (Join-Path $repositoryRoot '.codex\AGENTS.md'),
            (Join-Path $repositoryRoot '.cursor\AGENTS.md')
        )) {
            foreach ($mcpName in $forbiddenByMcp.Keys) {
                $block = Get-McpGuidanceBlock -Path $agentsPath -McpName $mcpName
                $block | Should Not BeNullOrEmpty
                foreach ($token in $forbiddenByMcp[$mcpName]) {
                    $block | Should Not Match ([regex]::Escape($token))
                }
            }
        }
    }

    It 'Codex and Cursor skills contain the operation procedures' {
        $requiredByMcp = @{
            serena = @('initial_instructions', 'serena project index', 'get_current_config', 'activate_project', 'find_symbol', 'get_symbols_overview', 'find_referencing_symbols')
            'context-mode' = @('ctx_execute', 'ctx_search', 'ctx_index')
            context7 = @('CONTEXT7_API_KEY', 'resolve-library-id', 'query-docs')
            codegraph = @('codegraph init', 'codegraph sync', 'codegraph_explore')
            'browser-reader' = @('browser_open_url', 'browser_inspect_dom', 'browser_query_elements', 'browser_get_text', 'needs_human_verification')
        }

        foreach ($mcpName in $requiredByMcp.Keys) {
            $codexPath = Join-Path $repositoryRoot ".codex\skills\$mcpName\SKILL.md"
            $cursorPath = Join-Path $repositoryRoot ".cursor\skills\$mcpName\SKILL.md"
            $codexSkill = Get-Content -Raw -LiteralPath $codexPath
            $cursorSkill = Get-Content -Raw -LiteralPath $cursorPath

            foreach ($token in $requiredByMcp[$mcpName]) {
                $codexSkill | Should Match ([regex]::Escape($token))
                $cursorSkill | Should Match ([regex]::Escape($token))
            }

            if ($mcpName -eq 'serena') {
                $codexSkill | Should Match 'Edit tool priority for Codex'
                $cursorSkill | Should Match 'Edit tool priority for Cursor'
                $cursorSkill | Should Not Be $codexSkill
            }
            elseif ($mcpName -eq 'context-mode') {
                $codexSkill | Should Match '`ctx_batch`'
                $codexSkill | Should Not Match 'ctx_batch_execute|ctx_execute_file|ctx_fetch_and_index'
                $cursorSkill | Should Be $codexSkill
            }
            else {
                $cursorSkill | Should Be $codexSkill
            }
        }
    }

    It 'Cursor MCP compatibility rules only point to AGENTS and skills' {
        $contextModeRule = Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot '.cursor\rules\context-mode.mdc')
        $context7Rule = Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot '.cursor\rules\context7.mdc')

        $contextModeRule | Should Match '\.cursor/AGENTS\.md'
        $contextModeRule | Should Match '\.cursor/skills/context-mode/SKILL\.md'
        $contextModeRule | Should Not Match 'ctx_execute|ctx_batch_execute|ctx_search'
        $context7Rule | Should Match '\.cursor/AGENTS\.md'
        $context7Rule | Should Match '\.cursor/skills/context7/SKILL\.md'
        $context7Rule | Should Not Match 'CONTEXT7_API_KEY|resolve-library-id|query-docs'

        $browserReaderRule = Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot '.cursor\rules\browser-reader.mdc')
        $browserReaderRule | Should Match '\.cursor/AGENTS\.md'
        $browserReaderRule | Should Match '\.cursor/skills/browser-reader/SKILL\.md'
        $browserReaderRule | Should Not Match 'browser_open_url|browser_inspect_dom|browser_query_elements|browser_get_text'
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
        $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds @('codex.wpf-app-design') -Catalog $catalog)
        $prereqs.Count | Should Be 0
        $plan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        $plan.Count | Should Be 0
        $nullPlan = @(Get-PrerequisiteInstallPlan -Prerequisites $null)
        $nullPlan.Count | Should Be 0
    }
}

Describe 'Dotnet version list check' {
    It 'SDK一覧でメジャーバージョン10以上を判定できる' {
        Test-DotnetVersionListHasMinimumMajor -Lines @('10.0.100 [C:\Program Files\dotnet\sdk]') -MinimumMajor 10 | Should Be $true
        Test-DotnetVersionListHasMinimumMajor -Lines @('11.0.101 [C:\Program Files\dotnet\sdk]') -MinimumMajor 10 | Should Be $true
        Test-DotnetVersionListHasMinimumMajor -Lines @('10.0.100-preview.1 [C:\Program Files\dotnet\sdk]') -MinimumMajor 10 | Should Be $true
        Test-DotnetVersionListHasMinimumMajor -Lines @('9.0.321 [C:\Program Files\dotnet\sdk]', '11.0.101 [C:\Program Files\dotnet\sdk]') -MinimumMajor 10 | Should Be $true

        Test-DotnetVersionListHasMinimumMajor -Lines @('9.0.321 [C:\Program Files\dotnet\sdk]') -MinimumMajor 10 | Should Be $false
        Test-DotnetVersionListHasMinimumMajor -Lines $null -MinimumMajor 10 | Should Be $false
        Test-DotnetVersionListHasMinimumMajor -Lines @() -MinimumMajor 10 | Should Be $false
    }

    It 'ランタイム一覧で指定プレフィックスのメジャーバージョン10以上を判定できる' {
        Test-DotnetVersionListHasMinimumMajor -Lines @('Microsoft.WindowsDesktop.App 10.0.16 [C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App]') -MinimumMajor 10 -Prefix 'Microsoft.WindowsDesktop.App' | Should Be $true
        Test-DotnetVersionListHasMinimumMajor -Lines @('Microsoft.WindowsDesktop.App 11.0.1 [C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App]') -MinimumMajor 10 -Prefix 'Microsoft.WindowsDesktop.App' | Should Be $true
        Test-DotnetVersionListHasMinimumMajor -Lines @(
            'Microsoft.WindowsDesktop.App 9.0.23 [C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App]'
            'Microsoft.NETCore.App 11.0.1 [C:\Program Files\dotnet\shared\Microsoft.NETCore.App]'
        ) -MinimumMajor 10 -Prefix 'Microsoft.WindowsDesktop.App' | Should Be $false
    }
}
