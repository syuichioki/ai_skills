$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Skill catalog loading' {
    It 'keeps the package index complete and unique' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        @($index.Packages).Count | Should Be 12
        @($index.Packages | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 12
        $index.PackageById.ContainsKey('mcp.serena') | Should Be $true
        $index.PackageById['codex.modern-web-guidance'].Optional | Should Be $true
    }

    It 'loads the catalog in Windows PowerShell when it contains Japanese descriptions' {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $catalogPath = Join-Path $repositoryRoot 'scripts\SkillCatalog.psd1'
        $escapedCatalogPath = $catalogPath.Replace("'", "''")
        $command = "`$catalog = Import-PowerShellDataFile -LiteralPath '$escapedCatalogPath' -ErrorAction Stop; @(`$catalog.PackageFiles).Count"

        $output = & $windowsPowerShell -NoProfile -NonInteractive -Command $command
        $LASTEXITCODE | Should Be 0
        (@($output) -join "`n") | Should Match '^12$'
    }

    It 'supports Antigravity WhatIf in Windows PowerShell' {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $scriptPath = Join-Path $repositoryRoot 'scripts\Manage-Skills.ps1'
        $escapedScriptPath = $scriptPath.Replace("'", "''")
        $command = "& '$escapedScriptPath' -Action Install -SkillId mcp.serena -Target Antigravity -SkipBootstrap -NoBackup -WhatIf"

        $output = & $windowsPowerShell -NoProfile -NonInteractive -Command $command
        $LASTEXITCODE | Should Be 0
        (@($output) -join "`n") | Should Match 'What if:'
    }

    It 'loads the complete catalog with the expected component count' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        @($catalog.Packages).Count | Should Be 12
        @($catalog.Components).Count | Should Be 59
        @($catalog.Components | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 59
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
            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot)
            $marks = New-SkillPackageMarkMap -Rows $rows
            $baseline = Copy-SkillPackageMarkMap -Marks $marks
            $parentIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish')
            $childIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish.visual-check')

            $childIndex | Should Be ($parentIndex + 1)
            $rows[$childIndex].Depth | Should Be 1
            $rows[$childIndex].ParentPackageId | Should Be 'codex.wpf-polish'
            $marks['codex.wpf-polish'] | Should Be 'Absent'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $childIndex -Marks $marks -Baseline $baseline -Select $true)
            $marks['codex.wpf-polish'] | Should Be 'KeepOrInstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'KeepOrInstall'

            $change = Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Marks $marks -Baseline $baseline -Select $false
            $marks['codex.wpf-polish'] | Should Be 'Absent'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'
            [string]::IsNullOrWhiteSpace($change.Message) | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'initializes installed packages as checked and restores children to baseline when re-checking a parent' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-marks-test-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish.visual-check') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot)
            $marks = New-SkillPackageMarkMap -Rows $rows
            $baseline = Copy-SkillPackageMarkMap -Marks $marks
            $parentIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish')
            $childIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish.visual-check')

            $marks['codex.wpf-polish'] | Should Be 'KeepOrInstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'KeepOrInstall'
            (Get-SkillPackageMarkChar -Mark $marks['codex.wpf-polish']) | Should Be '*'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Marks $marks -Baseline $baseline -Select $false)
            $marks['codex.wpf-polish'] | Should Be 'Absent'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'

            $changes = Get-SkillPackageDesiredChanges -Rows $rows -Marks $marks -Baseline $baseline
            $changes.UninstallIds | Should Be @('codex.wpf-polish', 'codex.wpf-polish.visual-check')

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Marks $marks -Baseline $baseline -Select $true)
            $marks['codex.wpf-polish'] | Should Be 'KeepOrInstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'KeepOrInstall'
            (Get-SkillPackageDesiredChanges -Rows $rows -Marks $marks -Baseline $baseline).HasChanges | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'marks reinstall with R and resolves install/uninstall/reinstall deltas' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-delta-test-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot)
            $marks = New-SkillPackageMarkMap -Rows $rows
            $baseline = Copy-SkillPackageMarkMap -Marks $marks
            $parentIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish')
            $childIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish.visual-check')

            $reinstallChange = Set-SkillPackageReinstallMark -Rows $rows -Cursor $parentIndex -Marks $marks
            [string]::IsNullOrWhiteSpace($reinstallChange.Message) | Should Be $true
            $marks['codex.wpf-polish'] | Should Be 'Reinstall'
            (Get-SkillPackageMarkChar -Mark 'Reinstall') | Should Be 'R'

            $blocked = Set-SkillPackageReinstallMark -Rows $rows -Cursor $childIndex -Marks $marks
            [string]::IsNullOrWhiteSpace($blocked.Message) | Should Be $false
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $childIndex -Marks $marks -Baseline $baseline -Select $true)
            $marks['codex.wpf-polish'] | Should Be 'Reinstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'KeepOrInstall'

            $changes = Get-SkillPackageDesiredChanges -Rows $rows -Marks $marks -Baseline $baseline
            $changes.InstallIds | Should Be @('codex.wpf-polish.visual-check')
            $changes.ReinstallIds | Should Be @('codex.wpf-polish')
            $changes.UninstallIds.Count | Should Be 0
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'restores an unchecked optional child to Absent when its parent is re-checked' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-restore-test-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('codex.wpf-polish') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot)
            $marks = New-SkillPackageMarkMap -Rows $rows
            $baseline = Copy-SkillPackageMarkMap -Marks $marks
            $parentIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish')
            $childIndex = [Array]::IndexOf(@($rows | ForEach-Object { $_.Package.Id }), 'codex.wpf-polish.visual-check')

            $marks['codex.wpf-polish'] | Should Be 'KeepOrInstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $childIndex -Marks $marks -Baseline $baseline -Select $true)
            $marks['codex.wpf-polish.visual-check'] | Should Be 'KeepOrInstall'

            [void](Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Marks $marks -Baseline $baseline -Select $false)
            [void](Set-SkillPackageSelection -Rows $rows -Cursor $parentIndex -Marks $marks -Baseline $baseline -Select $true)
            $marks['codex.wpf-polish'] | Should Be 'KeepOrInstall'
            $marks['codex.wpf-polish.visual-check'] | Should Be 'Absent'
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

    It 'installs client-specific Serena edit priorities' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-serena-priority-test-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            $codexSkill = Get-Content -Raw (Join-Path $destinationRoot '.codex\skills\serena\SKILL.md')
            $cursorSkill = Get-Content -Raw (Join-Path $destinationRoot '.cursor\skills\serena\SKILL.md')
            $commonGuidance = Get-Content -Raw (Join-Path $destinationRoot '.codex\AGENTS.md')
            $hookConfig = Get-Content -Raw (Join-Path $repositoryRoot 'config\mcp\context-mode.codex.hooks.json')

            $codexSkill | Should Match 'Edit tool priority for Codex'
            $codexSkill | Should Match 'Prefer `apply_patch` as the primary local editing mechanism'
            $codexSkill | Should Match 'find_referencing_symbols'
            $cursorSkill | Should Match 'Edit tool priority for Cursor'
            $cursorSkill | Should Match 'replace_symbol_body'
            $cursorSkill | Should Match 'replace_in_files.*dry_run=True'
            $cursorSkill | Should Match 'Use `apply_patch` as a fallback'
            $codexSkill | Should Not Be $cursorSkill
            $commonGuidance | Should Not Match 'apply_patch'
            $hookConfig | Should Match 'apply_patch'
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'filters package rows and selection state by the selected AI target' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-target-rows-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $antigravityRows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity)
            @($antigravityRows | ForEach-Object { $_.Package.Id }) | Should Be @('mcp.serena', 'mcp.context-mode', 'mcp.context7', 'mcp.codegraph')
            foreach ($package in @($antigravityRows | ForEach-Object Package)) {
                @(Get-SkillPackageComponentIds -Package $package -Target Antigravity).Count | Should Be 4
            }
            $antigravityRows[0].Package.Description | Should Be 'セマンティックなコード調査・編集'
            (Get-SkillConsoleRowText -Row $antigravityRows[0] -Index 0 -Cursor 0 -Marks @{ 'mcp.serena' = 'KeepOrInstall' }) | Should Match 'MCP: Serena\s+セマンティックなコード調査・編集'
            $rowTexts = @($antigravityRows | ForEach-Object -Begin { $index = 0 } -Process {
                $text = Get-SkillConsoleRowText -Row $_ -Index $index -Cursor 0 -Marks @{ 'mcp.serena' = 'KeepOrInstall'; 'mcp.context-mode' = 'KeepOrInstall'; 'mcp.context7' = 'KeepOrInstall'; 'mcp.codegraph' = 'KeepOrInstall' }
                $index++
                $text
            })
            $stateColumns = @($rowTexts | ForEach-Object {
                $stateStart = $_.IndexOf('Installed')
                Get-SkillConsoleDisplayWidth -Text $_.Substring(0, $stateStart)
            })
            @($stateColumns | Select-Object -Unique).Count | Should Be 1
            $limited = Limit-SkillConsoleText -Text 'MCP: Serena セマンティックなコード調査・編集' -Width 20
            ((Get-SkillConsoleDisplayWidth -Text $limited) -le 20) | Should Be $true
            (Get-SkillConsoleDisplayWidth -Text $limited) | Should Be 20

            $codexRows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex)
            ((@($codexRows | ForEach-Object { $_.Package.Id }) -join '|')) | Should Match 'codex.wpf-polish'
            ((@($codexRows | ForEach-Object { $_.Package.Id }) -join '|')) | Should Match 'mcp.serena'

            $antigravityState = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $codexState = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex
            $antigravityState.Marks['mcp.serena'] = 'KeepOrInstall'
            $codexState.Marks['mcp.serena'] | Should Be 'Absent'
            (Get-SkillConsoleKeysText) | Should Match 'Left/Right AI'
            (Get-SkillConsoleSelectedTargetText -Target Codex) | Should Be 'Selected AI: Codex'
            (New-SkillConsoleRenderer).HeaderRowCount | Should Be 4
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'installs and removes only Antigravity Serena components' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-antigravity-serena-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $configPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $configPath) | Out-Null
            [IO.File]::WriteAllText($configPath, '{"mcpServers":{"custom":{"command":"custom-server"}}}', [Text.UTF8Encoding]::new($false))

            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\serena\SKILL.md') | Should Be $true
            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\serena\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.cursor\skills\serena\SKILL.md') | Should Be $false
            $installed = Get-Content -Raw $configPath | ConvertFrom-Json
            $installed.mcpServers.custom.command | Should Be 'custom-server'
            $installed.mcpServers.serena.command | Should Be 'uvx'
            (@($installed.mcpServers.serena.args)[0]) | Should Be '--python'
            (@($installed.mcpServers.serena.args)[1]) | Should Be '3.13'

            Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -NoBackup
            $removed = Get-Content -Raw $configPath | ConvertFrom-Json
            $removed.mcpServers.custom.command | Should Be 'custom-server'
            ((@($removed.mcpServers.PSObject.Properties.Name) -join '|')) | Should Not Match '(^|\|)serena(\||$)'
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'treats an empty Antigravity MCP configuration file as unconfigured' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-antigravity-empty-mcp-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $configPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $configPath) | Out-Null
            [IO.File]::WriteAllText($configPath, '', [Text.UTF8Encoding]::new($false))

            $component = $catalog.ComponentById['component.antigravity.serena-mcp']
            (Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot).State | Should Be 'NotInstalled'

            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            $installed = Get-Content -Raw $configPath | ConvertFrom-Json
            $installed.mcpServers.serena.command | Should Be 'uvx'
            (@($installed.mcpServers.serena.args)[0]) | Should Be '--python'
            (@($installed.mcpServers.serena.args)[1]) | Should Be '3.13'
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'merges and removes only the managed Antigravity GEMINI.md guidance blocks' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-antigravity-guidance-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $guidancePath = Join-Path $destinationRoot '.gemini\GEMINI.md'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $guidancePath) | Out-Null
            [IO.File]::WriteAllText($guidancePath, "# Existing user rule`n", [Text.UTF8Encoding]::new($false))
            $packageIds = @('mcp.serena', 'mcp.context-mode', 'mcp.context7', 'mcp.codegraph')

            Invoke-SkillManagerOperation -Action Install -PackageIds $packageIds -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            $installed = Get-Content -Raw $guidancePath
            $installed | Should Match '# Existing user rule'
            $installed | Should Match 'AI_SKILLS_COMMON_GUIDANCE_(START|END)'
            foreach ($marker in @('SERENA', 'CONTEXT_MODE', 'CONTEXT7', 'CODEGRAPH')) {
                $installed | Should Match "AI_SKILLS_MCP_${marker}_START"
                $installed | Should Match "AI_SKILLS_MCP_${marker}_END"
            }

            Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.context7') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -NoBackup
            $removed = Get-Content -Raw $guidancePath
            $removed | Should Match '# Existing user rule'
            $removed | Should Match 'AI_SKILLS_COMMON_GUIDANCE_(START|END)'
            $removed | Should Not Match 'AI_SKILLS_MCP_CONTEXT7_(START|END)'
            foreach ($marker in @('SERENA', 'CONTEXT_MODE', 'CODEGRAPH')) {
                $removed | Should Match "AI_SKILLS_MCP_${marker}_START"
            }
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'merges every Antigravity MCP entry without replacing unrelated servers' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-antigravity-mcp-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $configPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $configPath) | Out-Null
            [IO.File]::WriteAllText($configPath, '{"mcpServers":{"custom":{"command":"custom-server"}}}', [Text.UTF8Encoding]::new($false))
            $componentIds = @('component.antigravity.serena-mcp', 'component.antigravity.context-mode-mcp', 'component.antigravity.context7-mcp', 'component.antigravity.codegraph-mcp')
            foreach ($componentId in $componentIds) {
                $component = $catalog.ComponentById[$componentId]
                $result = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
                Install-SkillComponentContent -Component $component -Result $result -RepositoryRoot $repositoryRoot
            }
            $installed = Get-Content -Raw $configPath | ConvertFrom-Json
            $installed.mcpServers.custom.command | Should Be 'custom-server'
            ((@($installed.mcpServers.PSObject.Properties.Name) -join '|')) | Should Match 'serena'
            ((@($installed.mcpServers.PSObject.Properties.Name) -join '|')) | Should Match 'context-mode'
            ((@($installed.mcpServers.PSObject.Properties.Name) -join '|')) | Should Match 'context7'
            ((@($installed.mcpServers.PSObject.Properties.Name) -join '|')) | Should Match 'codegraph'

            foreach ($componentId in $componentIds) {
                $component = $catalog.ComponentById[$componentId]
                $result = Get-SkillComponentState -Component $component -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot
                Remove-SkillComponentContent -Component $component -Result $result
            }
            $removed = Get-Content -Raw $configPath | ConvertFrom-Json
            $removed.mcpServers.custom.command | Should Be 'custom-server'
            @($removed.mcpServers.PSObject.Properties.Name).Count | Should Be 1
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'keeps Antigravity out of the legacy combined MCP component set' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        foreach ($packageId in @('mcp.serena', 'mcp.context-mode', 'mcp.context7', 'mcp.codegraph')) {
            ((@(Get-SkillPackageComponentIds -Package $catalog.PackageById[$packageId]) -join '|')) | Should Not Match 'component.antigravity.'
        }
    }

    It 'uses plugin-owned context-mode for Codex while preserving standalone clients' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        $package = $catalog.PackageById['mcp.context-mode']
        $codexComponents = @(Get-SkillPackageComponentIds -Package $package -Target Codex)
        $legacyComponents = @(Get-SkillPackageComponentIds -Package $package)
        $cursorComponents = @(Get-SkillPackageComponentIds -Package $package -Target Cursor)
        $antigravityComponents = @(Get-SkillPackageComponentIds -Package $package -Target Antigravity)

        (($codexComponents -join '|')) | Should Not Match 'component\.codex\.context-mode-(mcp|hooks)'
        (($legacyComponents -join '|')) | Should Not Match 'component\.codex\.context-mode-(mcp|hooks)'
        (($cursorComponents -join '|')) | Should Match 'component\.cursor\.context-mode-mcp'
        (($cursorComponents -join '|')) | Should Match 'component\.cursor\.context-mode-hooks'
        (($antigravityComponents -join '|')) | Should Match 'component\.antigravity\.context-mode-mcp'
    }

    It 'rejects unknown package IDs' {
        $threw = $false
        try { Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -PackageIds @('mcp.not-found') } catch { $threw = $true }
        $threw | Should Be $true
    }

    It 'provides Japanese help markdown for every catalog package' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        $utf8 = [Text.UTF8Encoding]::new($false)
        foreach ($entry in @($index.Packages)) {
            $packageId = [string]$entry.Id
            $helpPath = Join-Path $repositoryRoot ('scripts\Catalog\Help\{0}.md' -f $packageId)
            Test-Path -LiteralPath $helpPath -PathType Leaf | Should Be $true
            $raw = [IO.File]::ReadAllText($helpPath, $utf8)
            @($raw -split "`r?`n" | Where-Object { $_ -match '^##\s+' }).Count | Should BeGreaterThan 5
            $text = Get-SkillPackageHelpText -RepositoryRoot $repositoryRoot -PackageId $packageId
            $text.Length | Should BeGreaterThan 200
            $text | Should Be $raw
        }
    }

    It 'falls back when a help file is missing' {
        $text = Get-SkillPackageHelpText -RepositoryRoot $repositoryRoot -PackageId 'mcp.does-not-exist-help'
        $text | Should Match 'Catalog/Help/mcp.does-not-exist-help.md'
    }

    It 'wraps help text and clamps scroll offsets for the info dialog' {
        $lines = @(Format-SkillHelpLines -Text ("# Title`r`n`r`n" + ('X' * 25) + "`r`nshort") -Width 10)
        $lines[0] | Should Be 'Title'
        $lines[1] | Should Be ''
        $lines[2] | Should Be ('X' * 10)
        $lines[3] | Should Be ('X' * 10)
        $lines[4] | Should Be ('X' * 5)
        $lines[5] | Should Be 'short'

        $wide = [string][char]0x3042
        $wideLines = @(Format-SkillHelpLines -Text ($wide * 10) -Width 10)
        $wideLines.Count | Should Be 2
        $wideLines[0] | Should Be ($wide * 5)
        $wideLines[1] | Should Be ($wide * 5)
        (Get-SkillConsoleTextDisplayWidth -Text $wideLines[0]) | Should Be 10
        (Pad-SkillConsoleTextToDisplayWidth -Text ($wide * 3) -Width 10).Length | Should Be 7

        $renderer = [pscustomobject]@{ VtEnabled = $false; NativeHandle = [IntPtr]::Zero; OriginalMode = [uint32]0 }
        $state = New-SkillHelpDialogState -Title 'Demo' -Text (("line`n" * 40)) -Renderer $renderer
        $state.Layout = [pscustomobject]@{
            Left = 0; Top = 0; OuterWidth = 40; OuterHeight = 12; BodyVisible = 5; InnerWidth = 20; WindowWidth = 80; WindowHeight = 25
        }
        $state.Lines = @(Format-SkillHelpLines -Text (("line`n" * 40)) -Width 20)
        [void](Set-SkillHelpScrollOffset -State $state -Offset 1000)
        $state.Offset | Should Be (Get-SkillHelpScrollMax -LineCount $state.Lines.Count -BodyVisible 5)
        [void](Set-SkillHelpScrollOffset -State $state -Offset -3)
        $state.Offset | Should Be 0

        $scroll = @(Get-SkillHelpScrollbarChars -LineCount 40 -BodyVisible 5 -Offset 0)
        $scroll.Count | Should Be 5
        ($scroll -join '') | Should Match '#'
    }
}
