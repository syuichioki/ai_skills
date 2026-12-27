$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

function Invoke-BrowserReaderBridgeTestFixture {
    param([string]$RepositoryRoot, [scriptblock]$Test)

    $tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $destinationRoot = Join-Path $tempBase ('ai-skills-br-real-bridge-' + [guid]::NewGuid().ToString('N'))
    $bridgeProc = $null
    $listener = $null
    $prevDirEnv = $env:AI_SKILLS_BROWSER_READER_DIR
    try {
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $RepositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
        $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
        $runtimeConfig = Join-Path $root 'runtime\bridge-config.json'
        $extensionConfig = Join-Path $root 'extension\config.local.json'
        $statePath = Join-Path $root 'runtime\bridge-state.json'
        $oldToken = [string]((Get-Content -Raw -LiteralPath $runtimeConfig | ConvertFrom-Json).token)

        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $freePort = $listener.LocalEndpoint.Port
        $extensionListener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        try {
            $extensionListener.Start()
            $extensionPort = $extensionListener.LocalEndpoint.Port
        }
        finally { $extensionListener.Stop() }
        $listener.Stop()
        [IO.File]::WriteAllText($runtimeConfig, (([ordered]@{ port = $freePort; token = $oldToken; createdAt = [DateTime]::UtcNow.ToString('o') }) | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($extensionConfig, (([ordered]@{ port = $extensionPort; token = $oldToken }) | ConvertTo-Json), [Text.UTF8Encoding]::new($false))

        $bridgeScript = Join-Path $root 'server\bridge-server.mjs'
        $env:AI_SKILLS_BROWSER_READER_DIR = $root
        try { $bridgeProc = Start-Process -FilePath 'node' -ArgumentList ('"' + $bridgeScript + '"') -PassThru -WindowStyle Hidden }
        finally { $env:AI_SKILLS_BROWSER_READER_DIR = $prevDirEnv }

        $ready = $false
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Milliseconds 100
            try {
                $health = Invoke-RestMethod -Uri "http://127.0.0.1:$freePort/health" -Headers @{ 'X-Bridge-Token' = $oldToken } -TimeoutSec 1 -ErrorAction Stop
                if ($health.ok -and $health.pid -eq $bridgeProc.Id) { $ready = $true; break }
            }
            catch { }
        }
        $ready | Should Be $true
        $fixture = [pscustomobject]@{
            RepositoryRoot = $RepositoryRoot; DestinationRoot = $destinationRoot; Process = $bridgeProc; Token = $oldToken
            RuntimeConfig = $runtimeConfig; ExtensionConfig = $extensionConfig; StatePath = $statePath; Port = $freePort
        }
        & $Test $fixture
    }
    finally {
        $env:AI_SKILLS_BROWSER_READER_DIR = $prevDirEnv
        if ($null -ne $listener) { $listener.Stop() }
        if ($null -ne $bridgeProc -and -not $bridgeProc.HasExited) {
            Stop-Process -InputObject $bridgeProc -Force -ErrorAction SilentlyContinue
            $null = $bridgeProc.WaitForExit(3000)
        }
        if (Test-Path -LiteralPath $destinationRoot) {
            $resolved = (Resolve-Path -LiteralPath $destinationRoot).Path
            if ([IO.Path]::GetDirectoryName($resolved).TrimEnd('\') -ieq $tempBase.TrimEnd('\') -and [IO.Path]::GetFileName($resolved) -like 'ai-skills-br-real-bridge-*') {
                Remove-Item -LiteralPath $resolved -Force -Recurse
            }
        }
    }
}

Describe 'Skill catalog loading' {
    It 'keeps the package index complete and unique' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        @($index.Packages).Count | Should Be 14
        @($index.Packages | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 14
        $index.PackageById.ContainsKey('mcp.serena') | Should Be $true
        $index.PackageById['codex.modern-web-guidance'].Optional | Should Be $true
        $index.PackageById['mcp.browser-reader'].Optional | Should Be $true
        $index.PackageById['ai.peer-review'].Optional | Should Be $true
    }

    It 'uses Skill labels for AI-specific skills while retaining their target and package ID' {
        $index = Get-SkillCatalogIndex -RepositoryRoot $repositoryRoot
        $expected = @{
            'codex.delegate-to-cursor' = 'Skill: delegate-to-cursor'
            'codex.wpf-app-design' = 'Skill: wpf-app-design'
            'codex.wpf-polish' = 'Skill: wpf-polish'
            'codex.modern-web-guidance' = 'Skill: modern-web-guidance'
            'cursor.wpf-app-design' = 'Skill: wpf-app-design'
            'cursor.wpf-polish' = 'Skill: wpf-polish'
        }
        foreach ($id in $expected.Keys) {
            $entry = $index.PackageById[$id]
            $definition = Get-SkillPackageDefinition -CatalogIndex $index -RepositoryRoot $repositoryRoot -PackageId $id
            $entry.DisplayName | Should Be $expected[$id]
            $definition.Package.DisplayName | Should Be $expected[$id]
            $entry.Tool | Should Be ($id.Split('.')[0])
            $definition.Package.Tool | Should Be $entry.Tool
            $definition.Package.Id | Should Be $id
        }

        $index.PackageById['mcp.serena'].DisplayName | Should Be 'MCP: Serena'
        $index.PackageById['codex.wpf-polish.visual-check'].DisplayName | Should Be 'WPF visual verification addon'
        $index.PackageById['cursor.wpf-polish.visual-check'].DisplayName | Should Be 'WPF visual verification addon'
    }

    It 'loads the catalog in Windows PowerShell when it contains Japanese descriptions' {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $catalogPath = Join-Path $repositoryRoot 'scripts\SkillCatalog.psd1'
        $escapedCatalogPath = $catalogPath.Replace("'", "''")
        $command = "`$catalog = Import-PowerShellDataFile -LiteralPath '$escapedCatalogPath' -ErrorAction Stop; @(`$catalog.PackageFiles).Count"

        $output = & $windowsPowerShell -NoProfile -NonInteractive -Command $command
        $LASTEXITCODE | Should Be 0
        (@($output) -join "`n") | Should Match '^14$'
    }

    It 'supports Antigravity WhatIf in Windows PowerShell' {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $scriptPath = Join-Path $repositoryRoot 'scripts\Manage-Skills.ps1'
        $escapedScriptPath = $scriptPath.Replace("'", "''")
        $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-whatif-test-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
        try {
            $escapedTempRoot = $tempRoot.Replace("'", "''")
            $command = "& '$escapedScriptPath' -Action Install -SkillId mcp.serena -Target Antigravity -DestinationRoot '$escapedTempRoot' -SkipBootstrap -NoBackup -WhatIf"

            $output = & $windowsPowerShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $command
            $LASTEXITCODE | Should Be 0
            (@($output) -join "`n") | Should Match 'Update Antigravity Serena MCP entry'
            Test-Path -LiteralPath (Join-Path $tempRoot '.gemini\config\mcp_config.json') | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Force -Recurse }
        }
    }

    It 'loads the complete catalog with the expected component count' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        @($catalog.Packages).Count | Should Be 14
        @($catalog.Components).Count | Should Be 75
        @($catalog.Components | ForEach-Object Id | Sort-Object -Unique).Count | Should Be 75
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
            @($antigravityRows | ForEach-Object { $_.Package.Id }) | Should Be @('mcp.serena', 'mcp.context-mode', 'mcp.context7', 'mcp.codegraph', 'mcp.browser-reader', 'ai.peer-review')
            foreach ($package in @($antigravityRows | ForEach-Object Package)) {
                $expectedCount = switch ($package.Id) {
                    'ai.peer-review' { 3 }
                    'mcp.browser-reader' { 6 }
                    default { 4 }
                }
                @(Get-SkillPackageComponentIds -Package $package -Target Antigravity).Count | Should Be $expectedCount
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

    It 'installs and uninstalls mcp.browser-reader cleanly across multiple targets with IgnoreFiles' {
        # File-operation test: the real default port may belong to the user's bridge.
        Mock Get-BrowserReaderLoopbackPortState { 'Closed' }
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-browser-reader-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $extConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\extension\config.local.json'
            $runtimeConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\runtime\bridge-config.json'
            Test-Path -LiteralPath $extConfigPath | Should Be $true
            Test-Path -LiteralPath $runtimeConfigPath | Should Be $true

            $extConfig = Get-Content -Raw $extConfigPath | ConvertFrom-Json
            $runtimeConfig = Get-Content -Raw $runtimeConfigPath | ConvertFrom-Json
            $extConfig.token | Should Be $runtimeConfig.token
            $extConfig.port | Should Be $runtimeConfig.port

            # config.local.json は IgnoreFiles で除外されるため Installed 判定になること
            $agState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $agState.State | Should Be 'Installed'

            # Codex にも導入後、Codex だけ Uninstall しても共有 server/extension/runtime は保持されること
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -SkipBootstrap -NoBackup
            Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\browser-reader\SKILL.md') | Should Be $true
            Test-Path -LiteralPath (Join-Path $destinationRoot '.ai-skills\browser-reader\server\mcp-stdio.mjs') | Should Be $true
            Test-Path -LiteralPath $extConfigPath | Should Be $true
            Test-Path -LiteralPath $runtimeConfigPath | Should Be $true

            # 最後の Antigravity を Uninstall すると共有 server/extension/runtime まで削除されること
            Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.ai-skills\browser-reader') | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'preserves shared runtime token when migrating mcp.browser-reader from Codex to Cursor in one apply' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-migrate-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -SkipBootstrap -NoBackup
            $runtimeConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\runtime\bridge-config.json'
            $beforeToken = (Get-Content -Raw $runtimeConfigPath | ConvertFrom-Json).token

            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $targets = @('Codex', 'Cursor', 'Antigravity')
            $selectionStates = @{
                Codex = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex
                Cursor = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor
                Antigravity = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            }
            $selectionStates['Codex'].Marks['mcp.browser-reader'] = 'Absent'
            $selectionStates['Cursor'].Marks['mcp.browser-reader'] = 'KeepOrInstall'

            $changes = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates
            Invoke-SkillSelectionChanges -TargetChanges $changes -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.cursor\skills\browser-reader\SKILL.md') | Should Be $true
            Test-Path -LiteralPath $runtimeConfigPath | Should Be $true
            $afterToken = (Get-Content -Raw $runtimeConfigPath | ConvertFrom-Json).token
            $afterToken -ceq $beforeToken | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'cancels source uninstall when destination install force prompt is declined during migration' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-cancel-migrate-' + [guid]::NewGuid().ToString('N'))
        try {
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -SkipBootstrap -NoBackup

            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $targets = @('Codex', 'Cursor', 'Antigravity')
            $selectionStates = @{
                Codex = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex
                Cursor = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor
                Antigravity = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            }
            $selectionStates['Codex'].Marks['mcp.browser-reader'] = 'Absent'
            $selectionStates['Cursor'].Marks['mcp.browser-reader'] = 'KeepOrInstall'
            $changes = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates

            # 選択確定後・適用前に移行先 Cursor 側へ差分のある SKILL.md が存在し、上書き確認プロンプトが発生する状態を作る
            $cursorSkillPath = Join-Path $destinationRoot '.cursor\skills\browser-reader\SKILL.md'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cursorSkillPath) | Out-Null
            [IO.File]::WriteAllText($cursorSkillPath, "# manual change`n", [Text.UTF8Encoding]::new($false))

            Mock Read-Host { return 'n' }
            Invoke-SkillSelectionChanges -TargetChanges $changes -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -PromptForForce -SkipBootstrap -NoBackup

            # Cursor 側は上書きされず、Codex 側もアンインストールされないこと
            (Get-Content -Raw $cursorSkillPath) | Should Match '# manual change'
            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\browser-reader\SKILL.md') | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'repairs case-only token mismatch as MissingRuntime' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-case-token-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $runtimeDir = Join-Path $destinationRoot '.ai-skills\browser-reader\runtime'
            $runtimeConfigPath = Join-Path $runtimeDir 'bridge-config.json'
            $extConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\extension\config.local.json'
            $utf8 = [Text.UTF8Encoding]::new($false)

            # 1) トークンの大文字・小文字だけ異なる場合は MissingRuntime として検出し、通常 Install で修復できること
            $extCfg = Get-Content -Raw $extConfigPath | ConvertFrom-Json
            $upperToken = ([string]$extCfg.token).ToUpperInvariant()
            if ($upperToken -ceq [string]$extCfg.token) {
                $upperToken = ([string]$extCfg.token).ToLowerInvariant()
            }
            $mismatchObj = [ordered]@{ port = [int]$extCfg.port; token = $upperToken }
            [IO.File]::WriteAllText($extConfigPath, ($mismatchObj | ConvertTo-Json -Depth 5), $utf8)

            $mismatchState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $extComp = @($mismatchState.Components | Where-Object { $_.Component.Id -eq 'component.browser-reader.extension' })[0]
            $extComp.Result.State | Should Be 'MissingRuntime'

            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            $repairedExtCfg = Get-Content -Raw $extConfigPath | ConvertFrom-Json
            $repairedRunCfg = Get-Content -Raw $runtimeConfigPath | ConvertFrom-Json
            ($repairedExtCfg.token -ceq $repairedRunCfg.token) | Should Be $true

        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'matches only the exact installation bridge process and rejects other directories or reused PIDs' {
        $expectedRoot = 'C:\Temp\install-a\.ai-skills\browser-reader'
        $otherRoot = 'C:\Temp\install-b\.ai-skills\browser-reader'
        $startedAt = '2026-12-25T10:00:00.000Z'
        $validCreation = [DateTime]::Parse('2026-12-25T10:00:01Z').ToUniversalTime()
        $reusedCreation = [DateTime]::Parse('2026-12-25T10:05:00Z').ToUniversalTime()

        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $true
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "`"C:\Program Files\nodejs\node.exe`" `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $true
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node --no-warnings `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $true
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node other.mjs `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node -e `"console.log('$expectedRoot\server\bridge-server.mjs')`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node `"$expectedRoot\server\bridge-server.mjs.bak`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node `"$otherRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $otherRoot -StateStartedAt $startedAt -ProcessCreationDate $validCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'node.exe' -CommandLine "node `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot -StateBaseDir $expectedRoot -StateStartedAt $startedAt -ProcessCreationDate $reusedCreation) | Should Be $false
        (Test-BrowserReaderBridgeProcessMatch -ProcessName 'other.exe' -CommandLine "other `"$expectedRoot\server\bridge-server.mjs`"" -ExpectedRoot $expectedRoot) | Should Be $false
    }

    It 'keeps optional package guidance out of AGENTS.common.md' {
        $commonPath = Join-Path $repositoryRoot 'config\AGENTS.common.md'
        $commonContent = [IO.File]::ReadAllText($commonPath, [Text.UTF8Encoding]::new($false))
        foreach ($forbidden in @('Browser Reader', 'browser-reader', 'modern-web-guidance', 'wpf-visual-check')) {
            $commonContent | Should Not Match ([regex]::Escape($forbidden))
        }
    }

    It 'keeps uninstalled packages NotInstalled even when shared common guidance is Changed' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-shared-changed-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.serena') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $geminiPath = Join-Path $destinationRoot '.gemini\GEMINI.md'
            $gemini = [IO.File]::ReadAllText($geminiPath, [Text.UTF8Encoding]::new($false))
            $modified = $gemini.Replace('<!-- AI_SKILLS_COMMON_GUIDANCE_END -->', "- Simulated drift line`n<!-- AI_SKILLS_COMMON_GUIDANCE_END -->")
            [IO.File]::WriteAllText($geminiPath, $modified, [Text.UTF8Encoding]::new($false))

            $rows = @(Get-SkillPackageRows -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity)
            $marks = New-SkillPackageMarkMap -Rows $rows
            $byId = @{}
            foreach ($row in $rows) { $byId[[string]$row.Package.Id] = $row }

            $byId['mcp.serena'].State | Should Be 'Changed'
            $marks['mcp.serena'] | Should Be 'KeepOrInstall'

            $byId['mcp.context7'].State | Should Be 'NotInstalled'
            $marks['mcp.context7'] | Should Be 'Absent'

            $byId['mcp.browser-reader'].State | Should Be 'NotInstalled'
            $marks['mcp.browser-reader'] | Should Be 'Absent'
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'applies interactive selection changes across multiple AI targets together' {
        # File-operation test: the real default port may belong to the user's bridge.
        Mock Get-BrowserReaderLoopbackPortState { 'Closed' }
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-multi-target-apply-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $targets = @('Codex', 'Cursor', 'Antigravity')
            $selectionStates = @{
                Codex = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex
                Cursor = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor
                Antigravity = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            }

            $selectionStates['Codex'].Marks['mcp.browser-reader'] = 'KeepOrInstall'
            $selectionStates['Antigravity'].Marks['mcp.browser-reader'] = 'KeepOrInstall'

            $allChanges = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates
            $allChanges.HasChanges | Should Be $true
            @($allChanges.Items | ForEach-Object { [string]$_.Target }) | Should Be @('Codex', 'Antigravity')
            $allChanges.Summary | Should Match '\[Codex\]'
            $allChanges.Summary | Should Match '\[Antigravity\]'
            $allChanges.Summary | Should Not Match '\[Cursor\]'

            Invoke-SkillSelectionChanges -TargetChanges $allChanges -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -SkipBootstrap -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\browser-reader\SKILL.md') | Should Be $true
            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\browser-reader\SKILL.md') | Should Be $true
            Test-Path -LiteralPath (Join-Path $destinationRoot '.cursor\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.ai-skills\browser-reader\server\mcp-stdio.mjs') | Should Be $true

            foreach ($t in $targets) {
                $selectionStates[$t] = New-SkillPackageSelectionState -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target $t
            }
            $selectionStates['Codex'].Marks['mcp.browser-reader'] = 'Absent'
            $selectionStates['Antigravity'].Marks['mcp.browser-reader'] = 'Absent'

            $removeChanges = Get-SkillSelectionTargetChanges -Targets $targets -SelectionStates $selectionStates
            @($removeChanges.Items | ForEach-Object { [string]$_.Target }) | Should Be @('Codex', 'Antigravity')
            Invoke-SkillSelectionChanges -TargetChanges $removeChanges -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup

            Test-Path -LiteralPath (Join-Path $destinationRoot '.codex\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\browser-reader\SKILL.md') | Should Be $false
            Test-Path -LiteralPath (Join-Path $destinationRoot '.ai-skills\browser-reader') | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'rolls back mcp.browser-reader install when runtime config write fails and recovers on retry' {
        # File-operation test: the real default port may belong to the user's bridge.
        Mock Get-BrowserReaderLoopbackPortState { 'Closed' }
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-rollback-' + [guid]::NewGuid().ToString('N'))
        try {
            $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
            $runtimeConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\runtime\bridge-config.json'
            $extConfigPath = Join-Path $destinationRoot '.ai-skills\browser-reader\extension\config.local.json'

            # bridge-config.json のパスにディレクトリを作成し、初回設定書き込みを確実に失敗させる
            New-Item -ItemType Directory -Force -Path $runtimeConfigPath | Out-Null

            $threw = $false
            try {
                Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            }
            catch {
                $threw = $true
            }
            $threw | Should Be $true

            # ロールバックされているため Installed ではなく NotInstalled に戻ること
            $failedState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $failedState.State | Should Be 'NotInstalled'
            Test-Path -LiteralPath (Join-Path $destinationRoot '.gemini\config\skills\browser-reader\SKILL.md') | Should Be $false

            # 妨害ディレクトリを除去し、通常の Install（-Force なし）で復旧すること
            Remove-Item -LiteralPath $runtimeConfigPath -Force -Recurse
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $recoveredState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $recoveredState.State | Should Be 'Installed'
            Test-Path -LiteralPath $runtimeConfigPath -PathType Leaf | Should Be $true
            Test-Path -LiteralPath $extConfigPath -PathType Leaf | Should Be $true

            # bridge-config.json が欠落した場合は MissingRuntime -> パッケージ Changed として検出され、
            # 通常の Install（-Force なし）だけで復旧できること
            Remove-Item -LiteralPath $runtimeConfigPath -Force
            $missingCfgState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $missingCfgState.State | Should Be 'Changed'
            $extComp = @($missingCfgState.Components | Where-Object { $_.Component.Id -eq 'component.browser-reader.extension' })[0]
            $extComp.Result.State | Should Be 'MissingRuntime'

            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            $repairedState = Get-SkillPackageState -Package $catalog.PackageById['mcp.browser-reader'] -Catalog $catalog -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity
            $repairedState.State | Should Be 'Installed'
            Test-Path -LiteralPath $runtimeConfigPath -PathType Leaf | Should Be $true
            Test-Path -LiteralPath $extConfigPath -PathType Leaf | Should Be $true

            # 配布ファイル本体（popup.js）を手編集した場合は引き続き Changed となり -Force なしの Install が停止すること
            $popupPath = Join-Path $destinationRoot '.ai-skills\browser-reader\extension\popup.js'
            Add-Content -LiteralPath $popupPath -Value "`n// manual edit"
            $editedThrew = $false
            try {
                Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            }
            catch {
                $editedThrew = $true
            }
            $editedThrew | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'detects Chrome Secure Preferences registration and emits Browser Reader startup reminder only when missing' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-reminder-' + [guid]::NewGuid().ToString('N'))
        $fakeUserData = Join-Path $destinationRoot 'chrome-user-data'
        $defaultProfile = Join-Path $fakeUserData 'Default'
        New-Item -ItemType Directory -Force -Path $defaultProfile | Out-Null
        $utf8 = [Text.UTF8Encoding]::new($false)
        try {
            $securePrefsPath = Join-Path $defaultProfile 'Secure Preferences'
            [IO.File]::WriteAllText($securePrefsPath, '{"extensions":{"settings":{}}}', $utf8)

            # 未導入時はリマインダーを出さない
            $beforeInstall = Get-BrowserReaderStartupReminder -DestinationRoot $destinationRoot -BrowserUserDataRoots @($fakeUserData) -AllowNonLiveDestination
            $beforeInstall.NeedsExtensionLoad | Should Be $false

            # 導入済み & Secure Preferences 未登録時はリマインダーを出す
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            $unregistered = Get-BrowserReaderStartupReminder -DestinationRoot $destinationRoot -BrowserUserDataRoots @($fakeUserData) -AllowNonLiveDestination
            $unregistered.NeedsExtensionLoad | Should Be $true
            $unregistered.ShortMessage | Should Match '未登録'

            # Secure Preferences に拡張パスが登録されていれば検出して非表示にする
            $extensionDir = Join-Path $destinationRoot '.ai-skills\browser-reader\extension'
            $prefsObj = @{
                extensions = @{
                    settings = @{
                        fakeext = @{
                            path = $extensionDir
                            location = 4
                        }
                    }
                }
            }
            [IO.File]::WriteAllText($securePrefsPath, ($prefsObj | ConvertTo-Json -Depth 10), $utf8)
            (Test-ChromeExtensionRegistered -ExtensionPath $extensionDir -BrowserUserDataRoots @($fakeUserData)) | Should Be $true
            $registered = Get-BrowserReaderStartupReminder -DestinationRoot $destinationRoot -BrowserUserDataRoots @($fakeUserData) -AllowNonLiveDestination
            $registered.NeedsExtensionLoad | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }

    It 'wraps cursor index across the top and bottom rows' {
        (Step-SkillCursorIndex -Cursor 0 -Delta -1 -Count 5) | Should Be 4
        (Step-SkillCursorIndex -Cursor 4 -Delta 1 -Count 5) | Should Be 0
        (Step-SkillCursorIndex -Cursor 2 -Delta -1 -Count 5) | Should Be 1
        (Step-SkillCursorIndex -Cursor 2 -Delta 1 -Count 5) | Should Be 3
        (Step-SkillCursorIndex -Cursor 0 -Delta -1 -Count 0) | Should Be 0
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
        (($cursorComponents -join '|')) | Should Not Match 'component\.cursor\.context-mode-hooks'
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

Describe 'Browser Reader HTTP shutdown integration' {
    It 'stops a real bridge by authenticated HTTP when CIM is unavailable and runtime config is lost' {
        Mock Get-CimInstance { throw 'CIM unavailable in test' }
        Invoke-BrowserReaderBridgeTestFixture -RepositoryRoot $repositoryRoot -Test {
            param($fixture)
            # Only the extension token and bridge-state.json contain enough information
            # to authenticate the old bridge at its actual port.
            Remove-Item -LiteralPath $fixture.RuntimeConfig -Force
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $fixture.RepositoryRoot -DestinationRoot $fixture.DestinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $fixture.Process.WaitForExit(3000) | Should Be $true
            Test-Path -LiteralPath $fixture.StatePath | Should Be $false
            $newRunCfg = Get-Content -Raw -LiteralPath $fixture.RuntimeConfig | ConvertFrom-Json
            $newExtCfg = Get-Content -Raw -LiteralPath $fixture.ExtensionConfig | ConvertFrom-Json
            ($newRunCfg.token -ceq $newExtCfg.token) | Should Be $true
            ($newRunCfg.token -cne $fixture.Token) | Should Be $true
        }
    }
}

Describe 'Browser Reader CIM fallback' {
    It 'uses verified CIM process identity when old HTTP credentials are unavailable' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-cim-unit-' + [guid]::NewGuid().ToString('N'))
        try {
            $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
            $runtimeDir = Join-Path $root 'runtime'
            New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
            $statePath = Join-Path $runtimeDir 'bridge-state.json'
            $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') }
            [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json))
            Mock Get-BrowserReaderLoopbackPortState { 'Open' }
            Mock Get-CimInstance {
                [pscustomobject]@{ Name = 'node.exe'; ProcessId = 12345; CommandLine = ('node "' + (Join-Path $root 'server\bridge-server.mjs') + '"'); CreationDate = [DateTime]::UtcNow }
                [pscustomobject]@{ Name = 'node.exe'; ProcessId = 67890; CommandLine = 'node "C:\unrelated\server\bridge-server.mjs"'; CreationDate = [DateTime]::UtcNow }
            }
            Mock Stop-BrowserReaderVerifiedProcess { }

            Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot

            Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 1 -Exactly -Scope It -ParameterFilter { $CimProcess.ProcessId -eq 12345 }
            Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It -ParameterFilter { $CimProcess.ProcessId -eq 67890 }
            Test-Path -LiteralPath $statePath | Should Be $false
            Test-Path -LiteralPath (Join-Path $runtimeDir 'bridge-config.json') | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }
}

Describe 'Browser Reader unrelated opaque CIM process' {
    It 'repairs a crashed bridge with stale state even when an unrelated node command line is unavailable' {
        $destinationRoot = Join-Path $TestDrive 'crashed-bridge'
        $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
        $runtimeDir = Join-Path $root 'runtime'
        $extensionDir = Join-Path $root 'extension'
        New-Item -ItemType Directory -Path $runtimeDir,$extensionDir -Force | Out-Null
        $statePath = Join-Path $runtimeDir 'bridge-state.json'
        $runtimeConfig = Join-Path $runtimeDir 'bridge-config.json'
        $extConfig = Join-Path $extensionDir 'config.local.json'
        $oldToken = 'a' * 64
        $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') }
        [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json))
        [IO.File]::WriteAllText($extConfig, (@{ port = 17823; token = $oldToken } | ConvertTo-Json))
        Mock Get-BrowserReaderLoopbackPortState { 'Closed' }
        Mock Get-CimInstance {
            [pscustomobject]@{ Name = 'node.exe'; ProcessId = 67890; CommandLine = $null; CreationDate = [DateTime]::UtcNow }
        }
        Mock Stop-BrowserReaderVerifiedProcess { throw 'Unrelated process must not be stopped' }

        Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot

        Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It
        Test-Path -LiteralPath $statePath | Should Be $false
        Test-Path -LiteralPath $runtimeConfig | Should Be $true
        (Test-BrowserReaderRuntimeConfigValid -DestinationRoot $destinationRoot) | Should Be $true
        $newConfig = Get-Content -Raw -LiteralPath $runtimeConfig | ConvertFrom-Json
        ($newConfig.token -cne $oldToken) | Should Be $true
    }
}

Describe 'Browser Reader opaque recorded process' {
    It 'still refuses to regenerate settings when the recorded live PID has no command line' {
        $destinationRoot = Join-Path $TestDrive 'unverified-bridge'
        $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
        $runtimeDir = Join-Path $root 'runtime'
        $extensionDir = Join-Path $root 'extension'
        New-Item -ItemType Directory -Path $runtimeDir,$extensionDir -Force | Out-Null
        $statePath = Join-Path $runtimeDir 'bridge-state.json'
        $runtimeConfig = Join-Path $runtimeDir 'bridge-config.json'
        $extConfig = Join-Path $extensionDir 'config.local.json'
        $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') } | ConvertTo-Json
        $credentials = @{ port = 17823; token = ('a' * 64) } | ConvertTo-Json
        [IO.File]::WriteAllText($statePath, $state)
        [IO.File]::WriteAllText($extConfig, $credentials)
        Mock Get-BrowserReaderLoopbackPortState { 'Open' }
        Mock Invoke-BrowserReaderAuthenticatedShutdown { [pscustomobject]@{ Matched = $false; Stopped = $false; ProcessId = 0 } }
        Mock Get-CimInstance {
            [pscustomobject]@{ Name = 'node.exe'; ProcessId = 12345; CommandLine = $null; CreationDate = [DateTime]::UtcNow }
        }
        Mock Test-BrowserReaderProcessExited { $false }
        Mock Stop-BrowserReaderVerifiedProcess { throw 'Must not force an unverified PID' }

        $errorMessage = ''
        try { Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot }
        catch { $errorMessage = $_.Exception.Message }
        $errorMessage | Should Match 'command line is unavailable for the recorded PID'
        Test-Path -LiteralPath $runtimeConfig | Should Be $false
        [IO.File]::ReadAllText($statePath) | Should Be $state
        [IO.File]::ReadAllText($extConfig) | Should Be $credentials
        Assert-MockCalled Test-BrowserReaderProcessExited -Times 1 -Exactly -Scope It -ParameterFilter { $ProcessId -eq 12345 }
        Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It
    }
}

Describe 'Browser Reader exited opaque recorded process' {
    It 'ignores a recorded PID which exited after the CIM snapshot' {
        $destinationRoot = Join-Path $TestDrive 'exited-bridge'
        $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
        $runtimeDir = Join-Path $root 'runtime'
        New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
        $statePath = Join-Path $runtimeDir 'bridge-state.json'
        $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') } | ConvertTo-Json
        [IO.File]::WriteAllText($statePath, $state)
        Mock Get-BrowserReaderLoopbackPortState { 'Closed' }
        Mock Get-CimInstance {
            [pscustomobject]@{ Name = 'node.exe'; ProcessId = 12345; CommandLine = $null; CreationDate = [DateTime]::UtcNow }
        }
        Mock Test-BrowserReaderProcessExited { $true }
        Mock Stop-BrowserReaderVerifiedProcess { throw 'Exited process must not be stopped' }

        Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot

        Test-Path -LiteralPath $statePath | Should Be $false
        Test-Path -LiteralPath (Join-Path $runtimeDir 'bridge-config.json') | Should Be $true
        Assert-MockCalled Test-BrowserReaderProcessExited -Times 1 -Exactly -Scope It -ParameterFilter { $ProcessId -eq 12345 }
        Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It
    }
}

Describe 'Browser Reader authenticated opaque process' {
    It 'still refuses to regenerate settings when an authenticated PID has not exited and CIM cannot identify it' {
        $destinationRoot = Join-Path $TestDrive 'authenticated-bridge'
        $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
        $runtimeDir = Join-Path $root 'runtime'
        $extensionDir = Join-Path $root 'extension'
        New-Item -ItemType Directory -Path $runtimeDir,$extensionDir -Force | Out-Null
        $extConfig = Join-Path $extensionDir 'config.local.json'
        $credentials = @{ port = 17823; token = ('a' * 64) } | ConvertTo-Json
        [IO.File]::WriteAllText($extConfig, $credentials)
        Mock Get-BrowserReaderLoopbackPortState { 'Open' }
        Mock Invoke-BrowserReaderAuthenticatedShutdown { [pscustomobject]@{ Matched = $true; Stopped = $false; ProcessId = 12345 } }
        Mock Get-CimInstance {
            [pscustomobject]@{ Name = 'node.exe'; ProcessId = 12345; CommandLine = $null; CreationDate = [DateTime]::UtcNow }
        }
        Mock Test-BrowserReaderProcessExited { $false }
        Mock Stop-BrowserReaderVerifiedProcess { throw 'Must not force an unverified PID' }

        $errorMessage = ''
        try { Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot }
        catch { $errorMessage = $_.Exception.Message }
        $errorMessage | Should Match 'shutdown could not be verified \(PID 12345\)'
        Test-Path -LiteralPath (Join-Path $runtimeDir 'bridge-config.json') | Should Be $false
        [IO.File]::ReadAllText($extConfig) | Should Be $credentials
        Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It
    }
}

Describe 'Browser Reader unavailable shutdown' {
    It 'preserves runtime state and credentials when neither authenticated shutdown nor CIM can verify exit' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-stop-failure-' + [guid]::NewGuid().ToString('N'))
        try {
            $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
            $runtimeDir = Join-Path $root 'runtime'
            $extensionDir = Join-Path $root 'extension'
            New-Item -ItemType Directory -Path $runtimeDir,$extensionDir -Force | Out-Null
            $statePath = Join-Path $runtimeDir 'bridge-state.json'
            $runtimeConfig = Join-Path $runtimeDir 'bridge-config.json'
            $extConfig = Join-Path $extensionDir 'config.local.json'
            $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') } | ConvertTo-Json
            $credentials = @{ port = 17823; token = ('a' * 64) } | ConvertTo-Json
            [IO.File]::WriteAllText($statePath, $state)
            [IO.File]::WriteAllText($extConfig, $credentials)
            Mock Get-BrowserReaderLoopbackPortState { 'Open' }
            Mock Invoke-BrowserReaderAuthenticatedShutdown { [pscustomobject]@{ Matched = $true; Stopped = $false; ProcessId = 12345 } }
            Mock Get-CimInstance { throw 'CIM unavailable in test' }
            Mock Test-BrowserReaderProcessExited { $false }
            Mock Stop-BrowserReaderVerifiedProcess { throw 'Must not force an unverified PID' }

            $errorMessage = ''
            try { Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot }
            catch { $errorMessage = $_.Exception.Message }
            $errorMessage | Should Match 'shutdown could not be verified'
            Test-Path -LiteralPath $runtimeConfig | Should Be $false
            [IO.File]::ReadAllText($statePath) | Should Be $state
            [IO.File]::ReadAllText($extConfig) | Should Be $credentials
            Assert-MockCalled Stop-BrowserReaderVerifiedProcess -Times 0 -Exactly -Scope It
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }
}

Describe 'Browser Reader verified stop failure' {
    It 'preserves state when a CIM-verified process cannot be stopped' {
        $destinationRoot = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-br-cim-failure-' + [guid]::NewGuid().ToString('N'))
        try {
            $root = Get-BrowserReaderRootPath -DestinationRoot $destinationRoot
            $runtimeDir = Join-Path $root 'runtime'
            New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
            $statePath = Join-Path $runtimeDir 'bridge-state.json'
            $state = @{ pid = 12345; port = 17823; baseDir = $root; startedAt = [DateTime]::UtcNow.ToString('o') } | ConvertTo-Json
            [IO.File]::WriteAllText($statePath, $state)
            Mock Get-BrowserReaderLoopbackPortState { 'Open' }
            Mock Get-CimInstance {
                [pscustomobject]@{ Name = 'node.exe'; ProcessId = 12345; CommandLine = ('node "' + (Join-Path $root 'server\bridge-server.mjs') + '"'); CreationDate = [DateTime]::UtcNow }
            }
            Mock Stop-BrowserReaderVerifiedProcess { throw 'Process did not exit' }

            $errorMessage = ''
            try { Sync-BrowserReaderRuntimeFiles -DestinationRoot $destinationRoot }
            catch { $errorMessage = $_.Exception.Message }
            $errorMessage | Should Match 'Process did not exit'
            [IO.File]::ReadAllText($statePath) | Should Be $state
            Test-Path -LiteralPath (Join-Path $runtimeDir 'bridge-config.json') | Should Be $false
        }
        finally {
            if (Test-Path -LiteralPath $destinationRoot) { Remove-Item -LiteralPath $destinationRoot -Force -Recurse }
        }
    }
}

Describe 'Browser Reader real process with simulated CIM identity' {
    It 'terminates only the verified real bridge when HTTP credentials are lost' {
        Invoke-BrowserReaderBridgeTestFixture -RepositoryRoot $repositoryRoot -Test {
            param($fixture)
            $root = Get-BrowserReaderRootPath -DestinationRoot $fixture.DestinationRoot
            $fixtureCim = [pscustomobject]@{
                Name = 'node.exe'
                ProcessId = $fixture.Process.Id
                CommandLine = ('node "' + (Join-Path $root 'server\bridge-server.mjs') + '"')
                CreationDate = $fixture.Process.StartTime
            }
            Mock Get-CimInstance { $fixtureCim }
            Remove-Item -LiteralPath $fixture.RuntimeConfig,$fixture.ExtensionConfig -Force
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $fixture.RepositoryRoot -DestinationRoot $fixture.DestinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $fixture.Process.WaitForExit(3000) | Should Be $true
            Test-Path -LiteralPath $fixture.StatePath | Should Be $false
            $newRunCfg = Get-Content -Raw -LiteralPath $fixture.RuntimeConfig | ConvertFrom-Json
            $newExtCfg = Get-Content -Raw -LiteralPath $fixture.ExtensionConfig | ConvertFrom-Json
            ($newRunCfg.token -ceq $newExtCfg.token) | Should Be $true
        }
    }
}

Describe 'Browser Reader failed shutdown transaction integration' {
    It 'rolls back runtime repair when the real old bridge cannot be authenticated or verified' {
        Mock Get-CimInstance { throw 'CIM unavailable in test' }
        Invoke-BrowserReaderBridgeTestFixture -RepositoryRoot $repositoryRoot -Test {
            param($fixture)
            $extension = Get-Content -Raw -LiteralPath $fixture.ExtensionConfig | ConvertFrom-Json
            do { $extension.token = New-BrowserReaderRandomToken } while ($extension.token -ceq $fixture.Token)
            [IO.File]::WriteAllText($fixture.ExtensionConfig, ($extension | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
            $previousExtension = [IO.File]::ReadAllText($fixture.ExtensionConfig)
            $previousState = [IO.File]::ReadAllText($fixture.StatePath)
            Remove-Item -LiteralPath $fixture.RuntimeConfig -Force

            $errorMessage = ''
            try {
                Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $fixture.RepositoryRoot -DestinationRoot $fixture.DestinationRoot -Target Antigravity -SkipBootstrap -NoBackup
            }
            catch { $errorMessage = $_.Exception.Message }
            $errorMessage | Should Match 'shutdown could not be verified'
            Test-Path -LiteralPath $fixture.RuntimeConfig | Should Be $false
            [IO.File]::ReadAllText($fixture.ExtensionConfig) | Should Be $previousExtension
            [IO.File]::ReadAllText($fixture.StatePath) | Should Be $previousState
            $fixture.Process.WaitForExit(100) | Should Be $false
            $health = Invoke-RestMethod -Uri "http://127.0.0.1:$($fixture.Port)/health" -Headers @{ 'X-Bridge-Token' = $fixture.Token } -TimeoutSec 2 -ErrorAction Stop
            $health.ok | Should Be $true
        }
    }
}

Describe 'Browser Reader real CIM shutdown integration' {
    $realCimAvailable = $false
    try {
        $self = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop
        $realCimAvailable = ($null -ne $self -and $self.CreationDate -is [DateTime] -and -not [string]::IsNullOrWhiteSpace([string]$self.CommandLine))
    }
    catch { }
    It 'stops a real bridge through CIM when no valid HTTP credentials remain (requires CIM)' -Skip:(-not $realCimAvailable) {
        Invoke-BrowserReaderBridgeTestFixture -RepositoryRoot $repositoryRoot -Test {
            param($fixture)
            Remove-Item -LiteralPath $fixture.RuntimeConfig,$fixture.ExtensionConfig -Force
            Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.browser-reader') -RepositoryRoot $fixture.RepositoryRoot -DestinationRoot $fixture.DestinationRoot -Target Antigravity -SkipBootstrap -NoBackup

            $fixture.Process.WaitForExit(3000) | Should Be $true
            Test-Path -LiteralPath $fixture.StatePath | Should Be $false
            $newRunCfg = Get-Content -Raw -LiteralPath $fixture.RuntimeConfig | ConvertFrom-Json
            $newExtCfg = Get-Content -Raw -LiteralPath $fixture.ExtensionConfig | ConvertFrom-Json
            ($newRunCfg.token -ceq $newExtCfg.token) | Should Be $true
        }
    }
}
