$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
. (Join-Path $repositoryRoot 'scripts\Private\SkillManager.ps1')

Describe 'Prerequisite version validation and merging' {
    It 'merges duplicate node prerequisites keeping the highest MinVersion without mutating catalog' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -LoadAllComponents
        $prereqs = @(Get-SelectedPackagePrerequisites -PackageIds @('mcp.codegraph', 'mcp.context-mode') -Catalog $catalog)
        $nodeItems = @($prereqs | Where-Object { $_.Id -eq 'node' })
        $nodeItems.Count | Should Be 1
        $nodeItems[0].MinVersion | Should Be '24.15.0'
        ($catalog.PackageById['mcp.codegraph'].Prerequisites | Where-Object { $_.Id -eq 'node' }).MinVersion | Should Be '22.0.0'
    }

    It 'reports node as Outdated below MinVersion and clean when satisfied' {
        $prereqs = @(
            @{
                Id = 'node'
                DisplayName = 'Node.js'
                CheckCommand = 'node'
                AlternateCommands = @('npm', 'npx')
                WingetId = 'OpenJS.NodeJS.LTS'
                MinVersion = '24.15.0'
            }
        )
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        Mock -CommandName Get-SkillCommandVersion -MockWith { [version]'22.18.0' }
        $outdated = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        $outdated.Count | Should Be 1
        $outdated[0].Reason | Should Be 'Outdated'
        $outdated[0].MinVersion | Should Be ([version]'24.15.0')

        Mock -CommandName Get-SkillCommandVersion -MockWith { [version]'24.24.0' }
        $ok = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs)
        $ok.Count | Should Be 0
    }

    It 'lists UpgradeOnReinstall prerequisites on Reinstall action only' {
        $prereqs = @(
            @{
                Id = 'context-mode'
                DisplayName = 'context-mode'
                CheckCommand = 'context-mode'
                NpmPackage = 'context-mode'
                UpgradeOnReinstall = $true
            }
        )
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        $installPlan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs -Action Install)
        $installPlan.Count | Should Be 0

        $reinstallPlan = @(Get-PrerequisiteInstallPlan -Prerequisites $prereqs -Action Reinstall)
        $reinstallPlan.Count | Should Be 1
        $reinstallPlan[0].Reason | Should Be 'Upgrade'
        $reinstallPlan[0].Method | Should Be 'npm install -g context-mode@latest'
    }

    It 'fails on Missing and only warns on Outdated when SkipBootstrap is set' {
        $catalog = Get-SkillCatalogModel -RepositoryRoot $repositoryRoot -PackageIds @('mcp.context-mode')
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        Mock -CommandName Get-SkillCommandVersion -MockWith { [version]'22.18.0' }

        $notices = [Collections.Generic.List[string]]::new()
        $threw = $false
        try {
            Ensure-SkillPrerequisites -PackageIds @('mcp.context-mode') -Catalog $catalog -Action Install -SkipBootstrap -Notices $notices
        }
        catch {
            $threw = $true
        }
        $threw | Should Be $false
        ($notices.Count -gt 0) | Should Be $true

        Mock -CommandName Test-SkillCommandAvailable -MockWith { $false }
        $missingThrew = $false
        try {
            Ensure-SkillPrerequisites -PackageIds @('mcp.context-mode') -Catalog $catalog -Action Install -SkipBootstrap
        }
        catch {
            $missingThrew = $true
        }
        $missingThrew | Should Be $true
    }
}

Describe 'Automated Install/Reinstall hygiene hooks' {
    It 'removes deprecated Cursor context-mode hooks on Install and Uninstall while preserving user hooks' {
        $destinationRoot = Join-Path $TestDrive 'cursor-deprecated-hooks'
        $hooksPath = Join-Path $destinationRoot '.cursor\hooks.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
        $initial = @{
            version = 1
            hooks = @{
                preToolUse = @(
                    @{ command = 'keep-user-hook' },
                    @{ command = 'context-mode hook cursor pretooluse' }
                )
                stop = @(
                    @{ command = 'context-mode hook cursor stop' }
                )
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($hooksPath, $initial, [Text.UTF8Encoding]::new($false))

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor -NoBackup -SkipBootstrap

        $updated = Get-Content -Raw -LiteralPath $hooksPath | ConvertFrom-Json
        (@($updated.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'keep-user-hook') | Should Be $true
        (@($updated.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'context-mode hook cursor pretooluse') | Should Be $false
        ($updated.hooks.PSObject.Properties.Name -contains 'stop') | Should Be $false

        # Uninstall でも廃止フックが除去されユーザーフックは残ること
        [IO.File]::WriteAllText($hooksPath, $initial, [Text.UTF8Encoding]::new($false))
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor -NoBackup -SkipBootstrap
        $afterUninstall = Get-Content -Raw -LiteralPath $hooksPath | ConvertFrom-Json
        (@($afterUninstall.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'keep-user-hook') | Should Be $true
        (@($afterUninstall.hooks.preToolUse | ForEach-Object { $_.command }) -contains 'context-mode hook cursor pretooluse') | Should Be $false
    }

    It 'rolls back Cursor hooks cleanup when a subsequent step fails' {
        $destinationRoot = Join-Path $TestDrive 'cursor-hooks-rollback'
        $hooksPath = Join-Path $destinationRoot '.cursor\hooks.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
        $original = (@{ version = 1; hooks = @{ preToolUse = @(@{ command = 'context-mode hook cursor pretooluse' }) } } | ConvertTo-Json -Depth 10)
        [IO.File]::WriteAllText($hooksPath, $original, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $removed = Remove-DeprecatedCursorContextModeHooks -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp') -BackupContext @{} -NoBackup
            $removed | Should Be $true
            (Get-Content -Raw -LiteralPath $hooksPath) | Should Not Match 'context-mode hook cursor'
            $errs = @(Restore-SkillTransaction -Transaction $tx)
            $errs.Count | Should Be 0
            [IO.File]::ReadAllText($hooksPath) | Should Be $original
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'idempotently adds CodeGraph prompt-hook to Codex hooks.json preserving existing hooks' {
        $destinationRoot = Join-Path $TestDrive 'codex-codegraph-hook'
        $hooksPath = Join-Path $destinationRoot '.codex\hooks.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
        $initial = @{
            hooks = @{
                UserPromptSubmit = @(
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'context-mode hook --agent codex'; timeout = 5 }
                        )
                    }
                )
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($hooksPath, $initial, [Text.UTF8Encoding]::new($false))

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.codegraph') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup -SkipBootstrap
        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('mcp.codegraph') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup -SkipBootstrap -Force

        $updated = Get-Content -Raw -LiteralPath $hooksPath | ConvertFrom-Json
        $upsEntries = @($updated.hooks.UserPromptSubmit | ForEach-Object { @($_.hooks) })
        @($upsEntries | Where-Object { $_.command -eq 'context-mode hook --agent codex' }).Count | Should Be 1
        @($upsEntries | Where-Object { ($_.PSObject.Properties.Name -contains 'commandWindows') -and $_.commandWindows -eq 'codegraph.cmd prompt-hook' }).Count | Should Be 1
    }

    It 'keeps plaintext GitHub PAT untouched on non-live profile and writes no backup copy when migrating' {
        $destinationRoot = Join-Path $TestDrive 'cursor-pat-protect'
        $mcpPath = Join-Path $destinationRoot '.cursor\mcp.json'
        $backupRoot = Join-Path $TestDrive 'bkp2'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $fakeToken = 'ghp_TestDummyTokenValueForUnitTestOnly123'
        $initial = @{
            mcpServers = @{
                github = @{
                    url = 'https://api.githubcopilot.com/mcp/'
                    headers = @{
                        Authorization = $fakeToken
                    }
                }
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($mcpPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            # 非実プロファイル（通常呼び出し）では環境変数へ保存できないためトークンを消さずスキップ
            $skipped = Protect-CursorGitHubMcpToken -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot $backupRoot -BackupContext @{} -Notices $notices
            $skipped | Should Be $false
            [IO.File]::ReadAllText($mcpPath) | Should Match 'ghp_TestDummyTokenValueForUnitTestOnly123'
            ($notices -join "`n") | Should Not Match 'ghp_TestDummyTokenValueForUnitTestOnly123'

            # 明示的な SkipEnvironmentWrite 時は退避置換を行い、永続バックアップに平文を残さない
            $notices2 = [Collections.Generic.List[string]]::new()
            $migrated = Protect-CursorGitHubMcpToken -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot $backupRoot -BackupContext @{} -SkipEnvironmentWrite -Notices $notices2
            $migrated | Should Be $true
            $updatedRaw = [IO.File]::ReadAllText($mcpPath)
            $updatedRaw | Should Not Match 'ghp_TestDummyTokenValueForUnitTestOnly123'
            $updatedRaw | Should Match '\$\{env:GITHUB_PERSONAL_ACCESS_TOKEN\}'
            (Test-Path -LiteralPath $backupRoot) | Should Be $false
            ($notices2 -join "`n") | Should Not Match 'ghp_TestDummyTokenValueForUnitTestOnly123'
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'never copies .cursor/mcp.json containing plaintext GitHub PAT into persistent backup during Install/Reinstall without -NoBackup' {
        $destinationRoot = Join-Path $TestDrive 'cursor-pat-no-persistent-backup'
        $mcpPath = Join-Path $destinationRoot '.cursor\mcp.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $fakeToken = 'ghp_TestDummyTokenNeverBackedUp999'
        $initial = @{
            mcpServers = @{
                github = @{
                    url = 'https://api.githubcopilot.com/mcp/'
                    headers = @{
                        Authorization = "Bearer $fakeToken"
                    }
                }
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($mcpPath, $initial, [Text.UTF8Encoding]::new($false))

        # -NoBackup なしで Cursor 向け Install を実行しても、永続バックアップに平文 PAT が残らないこと
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Cursor -SkipBootstrap -Force

        $backupsDir = Join-Path $destinationRoot '.codex\backups\ai_skills'
        if (Test-Path -LiteralPath $backupsDir -PathType Container) {
            $leaked = @(Get-ChildItem -LiteralPath $backupsDir -Recurse -File -Force | Where-Object {
                [IO.File]::ReadAllText($_.FullName) -match 'ghp_TestDummyTokenNeverBackedUp999'
            })
            $leaked.Count | Should Be 0
        }
    }

    It 'migrates non-github Cursor server headers and stdio env secrets including Context7 keys' {
        $destinationRoot = Join-Path $TestDrive 'cursor-multi-secrets'
        $mcpPath = Join-Path $destinationRoot '.cursor\mcp.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $fakeGh = 'gho_TestDummyOAuthTokenForCursor123'
        $fakeC7 = 'ctx7sk-TestDummyContext7KeyForCursor456'
        $initial = @{
            mcpServers = @{
                'github-enterprise' = @{
                    url = 'https://api.example.com/mcp/'
                    headers = @{ Authorization = "Bearer $fakeGh" }
                }
                'context7-custom' = @{
                    command = 'npx'
                    args = @('-y', '@upstash/context7-mcp')
                    env = @{ CONTEXT7_API_KEY = $fakeC7 }
                }
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($mcpPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-CursorMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-c-multi') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $raw = [IO.File]::ReadAllText($mcpPath)
            $raw | Should Not Match $fakeGh
            $raw | Should Not Match $fakeC7
            $raw | Should Match 'Bearer \$\{env:GITHUB_PERSONAL_ACCESS_TOKEN\}'
            $raw | Should Match '\$\{env:CONTEXT7_API_KEY\}'
            $envLookup['GITHUB_PERSONAL_ACCESS_TOKEN'] | Should Be $fakeGh
            $envLookup['CONTEXT7_API_KEY'] | Should Be $fakeC7
            ($notices -join "`n") | Should Not Match $fakeGh
            ($notices -join "`n") | Should Not Match $fakeC7
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'migrates Codex config.toml inline headers, subtable headers, and stdio env without breaking other sections' {
        $destinationRoot = Join-Path $TestDrive 'codex-secrets'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        $fakeGh1 = 'ghp_TestDummyCodexInline123456'
        $fakeGh2 = 'github_pat_TestDummyCodexStdio7890'
        $fakeC7 = 'ctx7sk-TestDummyCodexC7Key123456'
        $initial = @"
model = "example-model"

[features]
hooks = true

[mcp_servers.github_http]
url = "https://api.githubcopilot.com/mcp/"
http_headers = { "Authorization" = "Bearer $fakeGh1", "X-Keep" = "1" }

[mcp_servers.context7_sub]
url = "https://mcp.context7.com/mcp"

[mcp_servers.context7_sub.http_headers]
CONTEXT7_API_KEY = "$fakeC7"

[mcp_servers.github_stdio]
command = "npx"
args = ["-y", "@modelcontextprotocol/server-github"]

[mcp_servers.github_stdio.env]
CUSTOM_GH_TOKEN = "$fakeGh2"

[mcp_servers.serena]
command = "uvx"
"@
        [IO.File]::WriteAllText($tomlPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-CodexMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-codex') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $raw = [IO.File]::ReadAllText($tomlPath)
            $raw | Should Not Match $fakeGh1
            $raw | Should Not Match $fakeGh2
            $raw | Should Not Match $fakeC7
            $raw | Should Match 'bearer_token_env_var = "GITHUB_PERSONAL_ACCESS_TOKEN"'
            $raw | Should Match '"X-Keep" = "1"|X-Keep = "1"'
            $raw | Should Match 'env_http_headers = \{ CONTEXT7_API_KEY = "CONTEXT7_API_KEY" \}'
            $raw | Should Match 'env_vars = \["CUSTOM_GH_TOKEN"\]'
            $raw | Should Not Match '\[mcp_servers\.context7_sub\.http_headers\]'
            $raw | Should Not Match '\[mcp_servers\.github_stdio\.env\]'
            $raw | Should Match '\[features\]'
            $raw | Should Match '\[mcp_servers\.serena\]'
            $envLookup['GITHUB_PERSONAL_ACCESS_TOKEN'] | Should Be $fakeGh1
            $envLookup['CONTEXT7_API_KEY'] | Should Be $fakeC7
            $envLookup['CUSTOM_GH_TOKEN'] | Should Be $fakeGh2
            ($notices -join "`n") | Should Not Match "$fakeGh1|$fakeGh2|$fakeC7"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'removes migrated stdio env keys in Antigravity while preserving HTTP headers with a warning' {
        $destinationRoot = Join-Path $TestDrive 'antigravity-secrets'
        $mcpPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $fakeStdio = 'ghp_TestDummyAgStdio123456789'
        $fakeHttp = 'ghp_TestDummyAgHttp987654321'
        $initial = @{
            mcpServers = @{
                github_stdio = @{
                    command = 'npx'
                    args = @('-y', '@modelcontextprotocol/server-github')
                    env = @{ GITHUB_PERSONAL_ACCESS_TOKEN = $fakeStdio }
                }
                empty_env_server = @{
                    command = 'node'
                    env = @{}
                }
                github_http = @{
                    serverUrl = 'https://api.githubcopilot.com/mcp/'
                    headers = @{ Authorization = "Bearer $fakeHttp" }
                }
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($mcpPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-AntigravityMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-ag') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $parsed = Get-Content -Raw -LiteralPath $mcpPath | ConvertFrom-Json
            ($parsed.mcpServers.github_stdio.PSObject.Properties.Name -contains 'env') | Should Be $false
            ($parsed.mcpServers.empty_env_server.PSObject.Properties.Name -contains 'env') | Should Be $true
            $parsed.mcpServers.github_http.headers.Authorization | Should Be "Bearer $fakeHttp"
            $envLookup['GITHUB_PERSONAL_ACCESS_TOKEN'] | Should Be $fakeStdio
            ($notices -join "`n") | Should Match '非対応'
            ($notices -join "`n") | Should Not Match "$fakeStdio|$fakeHttp"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'never copies Codex or Antigravity configs containing generic plaintext secrets into persistent backup' {
        $destinationRoot = Join-Path $TestDrive 'generic-no-backup'
        $codexPath = Join-Path $destinationRoot '.codex\config.toml'
        $agPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $codexPath), (Split-Path -Parent $agPath) | Out-Null
        $fakeAnthropic = 'sk-ant-TestDummySecretKeyValue123456'
        [IO.File]::WriteAllText($codexPath, "[mcp_servers.custom]`napi_key = `"$fakeAnthropic`"`n", [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($agPath, (@{ mcpServers = @{ custom = @{ env = @{ ANTHROPIC_API_KEY = $fakeAnthropic } } } } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))

        $bkpRoot = Join-Path $TestDrive 'bkp-generic'
        $bkpCtx = @{}
        Backup-SkillPath -Path $codexPath -DestinationRoot $destinationRoot -BackupRoot $bkpRoot -Context $bkpCtx
        Backup-SkillPath -Path $agPath -DestinationRoot $destinationRoot -BackupRoot $bkpRoot -Context $bkpCtx

        (Test-Path -LiteralPath $bkpRoot) | Should Be $false
    }

    It 'refuses to overwrite an existing user environment variable with a different token value' {
        $destinationRoot = Join-Path $TestDrive 'env-conflict'
        $mcpPath = Join-Path $destinationRoot '.cursor\mcp.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $existingSecret = 'ghp_ExistingDifferentTokenValue111'
        $newSecret = 'ghp_NewConflictingTokenValue222'
        [IO.File]::WriteAllText($mcpPath, (@{ mcpServers = @{ github = @{ headers = @{ Authorization = "Bearer $newSecret" } } } } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{ GITHUB_PERSONAL_ACCESS_TOKEN = $existingSecret }
            $changed = Protect-CursorMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-conflict') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $false
            [IO.File]::ReadAllText($mcpPath) | Should Match $newSecret
            $envLookup['GITHUB_PERSONAL_ACCESS_TOKEN'] | Should Be $existingSecret
            ($notices -join "`n") | Should Match '異なる値'
            ($notices -join "`n") | Should Not Match "$existingSecret|$newSecret"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'runs secret protection in Update-AiEnvironment even with -SkipSkillSync and respects -WhatIf' {
        $destinationRoot = Join-Path $TestDrive 'update-skip-sync-secret'
        $mcpPath = Join-Path $destinationRoot '.cursor\mcp.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpPath) | Out-Null
        $fakeToken = 'ghp_TestDummyUpdateSkipSyncToken333'
        [IO.File]::WriteAllText($mcpPath, (@{ mcpServers = @{ github = @{ headers = @{ Authorization = "Bearer $fakeToken" } } } } | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))

        $updateScript = Join-Path $repositoryRoot 'scripts\Update-AiEnvironment.ps1'
        $outWhatIf = (& $updateScript -DestinationRoot $destinationRoot -SkipCliUpdate -SkipSkillSync -WhatIf -NonInteractive 6>&1 | Out-String)
        $outWhatIf | Should Not Match $fakeToken
        [IO.File]::ReadAllText($mcpPath) | Should Match $fakeToken

        $outRun = (& $updateScript -DestinationRoot $destinationRoot -SkipCliUpdate -SkipSkillSync -NonInteractive 6>&1 | Out-String)
        $outRun | Should Not Match $fakeToken
        $outRun | Should Match '非実プロファイル'
    }

    It 'handles Codex single-line subtables, inline env, and multiline/object env_vars without losing entries' {
        $destinationRoot = Join-Path $TestDrive 'codex-edge-cases'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        $fakeSingleEnv = 'ghp_TestDummySingleLineEnv111111'
        $fakeSingleHdr = 'ctx7sk-TestDummySingleLineHdr22222'
        $fakeInlineEnv = 'gho_TestDummyInlineEnv33333333'
        $initial = @"
[mcp_servers.inline_env_srv]
env = { "INLINE_GH_TOKEN" = "$fakeInlineEnv", "KEEP_FLAG" = "1" }
env_vars = [
  "EXISTING_STR",
  { name = "REMOTE_TOKEN", source = "remote" }
]

[mcp_servers.single_sub_env.env]
SUB_GH_TOKEN = "$fakeSingleEnv"

[mcp_servers.single_sub_hdr.http_headers]
CONTEXT7_API_KEY = "$fakeSingleHdr"
"@
        [IO.File]::WriteAllText($tomlPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-CodexMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-codex-edge') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $raw = [IO.File]::ReadAllText($tomlPath)
            $raw | Should Not Match "$fakeSingleEnv|$fakeSingleHdr|$fakeInlineEnv"
            $raw | Should Match 'env = \{ "KEEP_FLAG" = "1" \}'
            $raw | Should Match '"EXISTING_STR"'
            $raw | Should Match '\{\s*name\s*=\s*"REMOTE_TOKEN",\s*source\s*=\s*"remote"\s*\}'
            $raw | Should Match '"INLINE_GH_TOKEN"'
            $raw | Should Match 'env_vars = \["SUB_GH_TOKEN"\]'
            $raw | Should Match 'env_http_headers = \{ CONTEXT7_API_KEY = "CONTEXT7_API_KEY" \}'
            $raw | Should Not Match '\[mcp_servers\.single_sub_env\.env\]'
            $raw | Should Not Match '\[mcp_servers\.single_sub_hdr\.http_headers\]'
            ([regex]::Matches($raw, '(?m)^\s*env_vars\s*=')).Count | Should Be 2
            $envLookup['INLINE_GH_TOKEN'] | Should Be $fakeInlineEnv
            $envLookup['SUB_GH_TOKEN'] | Should Be $fakeSingleEnv
            $envLookup['CONTEXT7_API_KEY'] | Should Be $fakeSingleHdr
            ($notices -join "`n") | Should Not Match "$fakeSingleEnv|$fakeSingleHdr|$fakeInlineEnv"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'preserves Codex [[array of tables]] blocks, migrates bearer_token, and handles trailing TOML comments' {
        $destinationRoot = Join-Path $TestDrive 'codex-aot-bearer-comments'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        $fakeGh = 'ghp_TestDummyBearerGhToken111111'
        $fakeC7 = 'ctx7sk-TestDummyBearerC7Token222222'
        $fakeCommentEnv = 'ghu_TestDummyEnvComment5555555'
        $initial = @"
[mcp_servers.bearer_gh]
url = "https://api.githubcopilot.com/mcp/"
bearer_token = "$fakeGh" # legacy field

[mcp_servers.bearer_c7]
url = "https://mcp.context7.com/mcp"
bearer_token = "$fakeC7" # context7 legacy field

[mcp_servers.commented_inline]
url = "https://example.com/mcp"
http_headers = { "Authorization" = "Bearer $fakeGh" } # inline comment
env = { "COMMENT_ENV_TOK" = "$fakeCommentEnv" } # env inline comment

[mcp_servers.sub_before_hooks.http_headers]
Authorization = "Bearer $fakeGh" # header comment

[[hooks.PreToolUse]]
matcher = "Bash"
command = "echo first"

[[hooks.PreToolUse]]
matcher = "Read"
command = "echo second"
"@
        [IO.File]::WriteAllText($tomlPath, $initial, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-CodexMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-codex-aot') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $raw = [IO.File]::ReadAllText($tomlPath)
            $raw | Should Not Match "$fakeGh|$fakeC7|$fakeCommentEnv"
            $raw | Should Not Match '(?m)^\s*bearer_token\s*='
            ([regex]::Matches($raw, '(?m)^\s*\[\[hooks\.PreToolUse\]\]\s*$')).Count | Should Be 2
            $raw | Should Match 'command = "echo first"'
            $raw | Should Match 'command = "echo second"'
            $raw | Should Not Match '\[mcp_servers\.sub_before_hooks\.http_headers\]'
            $raw | Should Match '\[mcp_servers\.sub_before_hooks\]'
            $hooksPos = $raw.IndexOf('[[hooks.PreToolUse]]')
            $subParentPos = $raw.IndexOf('[mcp_servers.sub_before_hooks]')
            ($subParentPos -gt $hooksPos) | Should Be $true
            $raw | Should Match 'env_vars = \["COMMENT_ENV_TOK"\]'
            $envLookup['GITHUB_PERSONAL_ACCESS_TOKEN'] | Should Be $fakeGh
            $envLookup['CONTEXT7_API_KEY'] | Should Be $fakeC7
            $envLookup['COMMENT_ENV_TOK'] | Should Be $fakeCommentEnv
            ($notices -join "`n") | Should Not Match "$fakeGh|$fakeC7|$fakeCommentEnv"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'preserves TOML multiline strings and nested arrays and keeps unparsed subtable lines' {
        $destinationRoot = Join-Path $TestDrive 'codex-multiline-unparsed'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        $fakeGh = 'ghp_TestDummyMultilineToken111111'
        $fakeC7 = 'ctx7sk-TestDummyUnparsedHdr222222'
        $fakeExtra = 'sk-ant-TestDummyUnparsedSecret33333'
        $initial = @"
developer_instructions = """
Keep this header-like line:
[not_a_table]
[[not_an_array_table]]
"""

matrix = [
  [1, 2]
]

[mcp_servers.sub_env_keep.env]
SUB_GH_TOKEN = "$fakeGh"
extra.nested = "$fakeExtra"

[mcp_servers.sub_hdr_keep.http_headers]
CONTEXT7_API_KEY = "$fakeC7"
x.custom = "keep-me"
"@
        [IO.File]::WriteAllText($tomlPath, $initial, [Text.UTF8Encoding]::new($false))

        $blocks = @(Get-TomlBlockList -Content $initial)
        @($blocks | Where-Object { $_.Name -eq 'not_a_table' -or $_.Name -eq 'not_an_array_table' }).Count | Should Be 0

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $envLookup = @{}
            $changed = Protect-CodexMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-codex-multi') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $envLookup -Notices $notices
            $changed | Should Be $true
            $raw = [IO.File]::ReadAllText($tomlPath)
            $raw | Should Not Match $fakeGh
            $raw | Should Not Match $fakeC7
            $raw | Should Match '\[not_a_table\]'
            $raw | Should Match '\[\[not_an_array_table\]\]'
            $raw | Should Match '  \[1, 2\]'
            $raw | Should Match '\[mcp_servers\.sub_env_keep\.env\]'
            $raw | Should Match 'extra\.nested = "'
            $raw | Should Match '\[mcp_servers\.sub_hdr_keep\.http_headers\]'
            $raw | Should Match 'x\.custom = "keep-me"'
            ($notices -join "`n") | Should Match '自動退避対象外'
            ($notices -join "`n") | Should Not Match "$fakeGh|$fakeC7|$fakeExtra"
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'continues safely with a warning when Cursor or Antigravity MCP JSON is malformed' {
        $destinationRoot = Join-Path $TestDrive 'malformed-mcp-json'
        $cursorPath = Join-Path $destinationRoot '.cursor\mcp.json'
        $agPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cursorPath), (Split-Path -Parent $agPath) | Out-Null
        $fakeGh = 'ghp_TestDummyMalformedJsonToken111'
        # PS 5.1 と PS 7 の両方で確実に解析失敗する不正 JSON（末尾閉じ括弧欠落）
        $brokenJson = "{`n  `"mcpServers`": { `"github`": { `"headers`": { `"Authorization`": `"Bearer $fakeGh`" } }`n"
        [IO.File]::WriteAllText($cursorPath, $brokenJson, [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($agPath, $brokenJson, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $changed = Protect-McpPlaintextSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-bad-json') -BackupContext @{} -Targets @('Cursor', 'Antigravity') -SkipEnvironmentWrite -ExistingEnvLookup @{} -Notices $notices
            $changed | Should Be $false
            ($notices -join "`n") | Should Match '\.cursor/mcp\.json の JSON を解析できなかった'
            ($notices -join "`n") | Should Match '\.gemini/config/mcp_config\.json の JSON を解析できなかった'
            ($notices -join "`n") | Should Not Match $fakeGh
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }

        $updateScript = Join-Path $repositoryRoot 'scripts\Update-AiEnvironment.ps1'
        $outRun = (& $updateScript -DestinationRoot $destinationRoot -SkipCliUpdate -SkipSkillSync -NonInteractive 6>&1 | Out-String)
        $outRun | Should Match 'JSON を解析できなかった'
        $outRun | Should Match 'Health Checks'
        $outRun | Should Match 'Invalid JSON detected in \.cursor\\mcp\.json'
        $outRun | Should Not Match $fakeGh
    }

    It 'warns when Cursor or Antigravity keeps plaintext secrets outside headers and env' {
        $destinationRoot = Join-Path $TestDrive 'json-outside-fields'
        $cursorPath = Join-Path $destinationRoot '.cursor\mcp.json'
        $agPath = Join-Path $destinationRoot '.gemini\config\mcp_config.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cursorPath), (Split-Path -Parent $agPath) | Out-Null
        $fakeCursorUrl = 'ghp_TestDummyCursorUrlSecret11111'
        $fakeCursorHdr = 'ctx7sk-TestDummyCursorHdrSecret2222'
        $fakeAgArgs = 'ctx7sk-TestDummyAgArgsSecret333333'
        $cursorJson = @{
            mcpServers = @{
                svc = @{
                    url = "https://example.com/mcp?token=$fakeCursorUrl"
                    headers = @{ CONTEXT7_API_KEY = $fakeCursorHdr }
                }
            }
        } | ConvertTo-Json -Depth 10
        $agJson = @{
            mcpServers = @{
                svc = @{
                    command = 'npx'
                    args = @('--api-key', $fakeAgArgs)
                }
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($cursorPath, $cursorJson, [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($agPath, $agJson, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $cursorNotices = [Collections.Generic.List[string]]::new()
            $cursorEnv = @{}
            $cursorChanged = Protect-CursorMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-c-out') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $cursorEnv -Notices $cursorNotices
            $cursorChanged | Should Be $true
            ($cursorNotices -join "`n") | Should Match '自動退避対象外'
            ($cursorNotices -join "`n") | Should Not Match "$fakeCursorUrl|$fakeCursorHdr"

            $agNotices = [Collections.Generic.List[string]]::new()
            $agChanged = Protect-AntigravityMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-ag-out') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup @{} -Notices $agNotices
            $agChanged | Should Be $false
            ($agNotices -join "`n") | Should Match '自動退避対象外'
            ($agNotices -join "`n") | Should Not Match $fakeAgArgs
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }

    It 'preserves Codex env plaintext and skips migration when parent env_vars array is unclosed' {
        $fakeSubToken = 'ghp_TestDummyUnclosedSubToken11111'
        $fakeInlineToken = 'gho_TestDummyUnclosedInlineToken22'

        # ケースA: サブテーブル [mcp_servers.broken_sub.env] の親 env_vars が未閉鎖
        $subRoot = Join-Path $TestDrive 'codex-unclosed-sub'
        $subToml = Join-Path $subRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $subToml) | Out-Null
        $subContent = @"
[mcp_servers.broken_sub.env]
SUB_GH_TOKEN = "$fakeSubToken"

[mcp_servers.broken_sub]
env_vars = [
  "KEEP"
"@
        [IO.File]::WriteAllText($subToml, $subContent, [Text.UTF8Encoding]::new($false))

        # ケースB: 親 [mcp_servers.broken_inline] のインライン env と未閉鎖 env_vars が同居
        $inlineRoot = Join-Path $TestDrive 'codex-unclosed-inline'
        $inlineToml = Join-Path $inlineRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $inlineToml) | Out-Null
        $inlineContent = @"
[mcp_servers.broken_inline]
env = { "INLINE_GH_TOKEN" = "$fakeInlineToken" }
env_vars = [
  "KEEP"
"@
        [IO.File]::WriteAllText($inlineToml, $inlineContent, [Text.UTF8Encoding]::new($false))

        $txSub = New-SkillTransaction -DestinationRoot $subRoot
        $txInline = New-SkillTransaction -DestinationRoot $inlineRoot
        try {
            $subNotices = [Collections.Generic.List[string]]::new()
            $subEnv = @{}
            $subChanged = Protect-CodexMcpSecrets -DestinationRoot $subRoot -Transaction $txSub -BackupRoot (Join-Path $TestDrive 'bkp-unclosed-sub') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $subEnv -Notices $subNotices
            $subChanged | Should Be $false
            $subRaw = [IO.File]::ReadAllText($subToml)
            $subRaw | Should Match '\[mcp_servers\.broken_sub\.env\]'
            $subRaw | Should Match $fakeSubToken
            $subEnv.Count | Should Be 0
            ($subNotices -join "`n") | Should Match 'env_vars 配列を解析できない'
            ($subNotices -join "`n") | Should Match '自動退避対象外'
            ($subNotices -join "`n") | Should Not Match $fakeSubToken

            $inlineNotices = [Collections.Generic.List[string]]::new()
            $inlineEnv = @{}
            $inlineChanged = Protect-CodexMcpSecrets -DestinationRoot $inlineRoot -Transaction $txInline -BackupRoot (Join-Path $TestDrive 'bkp-unclosed-inline') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $inlineEnv -Notices $inlineNotices
            $inlineChanged | Should Be $false
            $inlineRaw = [IO.File]::ReadAllText($inlineToml)
            $inlineRaw | Should Match 'env = \{ "INLINE_GH_TOKEN" ='
            $inlineRaw | Should Match $fakeInlineToken
            $inlineEnv.Count | Should Be 0
            ($inlineNotices -join "`n") | Should Match 'env_vars 配列を解析できない'
            ($inlineNotices -join "`n") | Should Match '自動退避対象外'
            ($inlineNotices -join "`n") | Should Not Match $fakeInlineToken
        }
        finally {
            Remove-SkillTransaction -Transaction $txSub
            Remove-SkillTransaction -Transaction $txInline
        }

        # ケースC: 未閉鎖 env_vars の後ろに別の [table] 見出し（']' を含む）が続く場合でも誤認せず保護すること
        $afterRoot = Join-Path $TestDrive 'codex-unclosed-before-table'
        $afterToml = Join-Path $afterRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $afterToml) | Out-Null
        $fakeAfterToken = 'ghp_TestDummyUnclosedBeforeTable333'
        $afterContent = @"
[mcp_servers.broken_before_table]
env = { "AFTER_GH_TOKEN" = "$fakeAfterToken" }
env_vars = [
  "KEEP"

[mcp_servers.other_server]
url = "https://example.com/mcp"
"@
        [IO.File]::WriteAllText($afterToml, $afterContent, [Text.UTF8Encoding]::new($false))

        $txAfter = New-SkillTransaction -DestinationRoot $afterRoot
        try {
            $afterNotices = [Collections.Generic.List[string]]::new()
            $afterEnv = @{}
            $afterChanged = Protect-CodexMcpSecrets -DestinationRoot $afterRoot -Transaction $txAfter -BackupRoot (Join-Path $TestDrive 'bkp-unclosed-after') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup $afterEnv -Notices $afterNotices
            $afterChanged | Should Be $false
            $afterRaw = [IO.File]::ReadAllText($afterToml)
            $afterRaw | Should Match $fakeAfterToken
            $afterRaw | Should Match '\[mcp_servers\.other_server\]'
            $afterEnv.Count | Should Be 0
            ($afterNotices -join "`n") | Should Match 'env_vars 配列を解析できない'
            ($afterNotices -join "`n") | Should Match '自動退避対象外'
            ($afterNotices -join "`n") | Should Not Match $fakeAfterToken
        }
        finally {
            Remove-SkillTransaction -Transaction $txAfter
        }
    }

    It 'warns when Codex config.toml has a plaintext secret only in the top-level preamble' {
        $destinationRoot = Join-Path $TestDrive 'codex-preamble-secret'
        $tomlPath = Join-Path $destinationRoot '.codex\config.toml'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tomlPath) | Out-Null
        $fakePreambleToken = 'ghp_TestDummyPreambleSecret123456'
        $content = @"
custom_top_level_token = "$fakePreambleToken"

[features]
hooks = true
"@
        [IO.File]::WriteAllText($tomlPath, $content, [Text.UTF8Encoding]::new($false))

        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $notices = [Collections.Generic.List[string]]::new()
            $changed = Protect-CodexMcpSecrets -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-preamble') -BackupContext @{} -SkipEnvironmentWrite -ExistingEnvLookup @{} -Notices $notices
            $changed | Should Be $false
            ($notices -join "`n") | Should Match '自動退避対象外'
            ($notices -join "`n") | Should Not Match $fakePreambleToken
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }
    }
}

Describe 'Update-AiEnvironment script contract' {
    It 'skips nvm use without blocking when non-elevated and NonInteractive' {
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        Mock -CommandName Test-IsProcessElevated -MockWith { $false }
        Mock -CommandName nvm -MockWith { '  24.24.0', '* 22.18.0 (Currently using 64-bit executable)' }
        $notices = [Collections.Generic.List[string]]::new()

        $ok = Invoke-NvmNodeUpgrade -MinVersion ([version]'24.15.0') -NonInteractive -Notices $notices
        $ok | Should Be $false
        ($notices -join "`n") | Should Match 'nvm use 24\.24\.0'
    }

    It 'supports WhatIf and NonInteractive without modifying a temp destination' {
        $tempRoot = Join-Path $TestDrive 'env-update-whatif'
        New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
        $scriptPath = Join-Path $repositoryRoot 'scripts\Update-AiEnvironment.ps1'

        & $scriptPath -DestinationRoot $tempRoot -SkipCliUpdate -NonInteractive -WhatIf
        $LASTEXITCODE | Should Be 0
        @(Get-ChildItem -LiteralPath $tempRoot -Force).Count | Should Be 0
    }

    It 'does not throw NativeCommandError under ErrorActionPreference Stop when uv writes info to stderr' {
        $fakeBin = Join-Path $TestDrive 'fake-uv-bin'
        New-Item -ItemType Directory -Force -Path $fakeBin | Out-Null
        $callLog = Join-Path $fakeBin 'calls.log'
        $uvCmd = @'
@echo off
>> "%AI_SKILLS_FAKE_UV_LOG%" echo %*
if "%1 %2"=="self update" (
  echo info: Checking for updates... 1>&2
  echo success: You're on the latest version 1>&2
  exit /b 0
)
if "%1 %2"=="tool list" (
  echo info: Listing tools... 1>&2
  echo serena-agent v0.1.0
  exit /b 0
)
if "%1 %2"=="tool upgrade" (
  echo info: Checking serena-agent... 1>&2
  exit /b 0
)
exit /b 0
'@
        [IO.File]::WriteAllText((Join-Path $fakeBin 'uv.cmd'), $uvCmd, [Text.Encoding]::ASCII)

        $oldPath = $env:PATH
        $oldPref = $ErrorActionPreference
        $oldLogEnv = $env:AI_SKILLS_FAKE_UV_LOG
        $notices = [Collections.Generic.List[string]]::new()
        try {
            $env:PATH = $fakeBin + [IO.Path]::PathSeparator + $oldPath
            $env:AI_SKILLS_FAKE_UV_LOG = $callLog
            $ErrorActionPreference = 'Stop'
            Invoke-UvSelfUpgrade -Notices $notices
        }
        finally {
            $env:PATH = $oldPath
            $env:AI_SKILLS_FAKE_UV_LOG = $oldLogEnv
            $ErrorActionPreference = $oldPref
        }

        $notices.Count | Should Be 0
        $calls = [IO.File]::ReadAllText($callLog)
        $calls | Should Match 'self update'
        $calls | Should Match 'tool list'
        $calls | Should Match 'tool upgrade serena-agent'
    }
}

Describe 'Next-steps Japanese checklist and unapproved hook detection' {
    It 'detects only unapproved Codex hooks against config.toml hooks.state' {
        $tempRoot = Join-Path $TestDrive 'codex-hook-state'
        $codexDir = Join-Path $tempRoot '.codex'
        New-Item -ItemType Directory -Force -Path $codexDir | Out-Null

        $hooksJson = @{
            hooks = @{
                PreToolUse = @(
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'node hook.mjs --agent codex'; timeout = 5 }
                        )
                    }
                )
                UserPromptSubmit = @(
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'node hook.mjs --agent codex'; timeout = 5 }
                        )
                    }
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'codegraph prompt-hook'; commandWindows = 'codegraph.cmd prompt-hook'; timeout = 60 }
                        )
                    }
                )
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText((Join-Path $codexDir 'hooks.json'), $hooksJson, [Text.UTF8Encoding]::new($false))

        $configToml = @"
[hooks.state]

[hooks.state."C:\\Users\\example\\.codex\\hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:aaa"

[hooks.state.'C:\Users\example\.codex\hooks.json:user_prompt_submit:0:0']
trusted_hash = "sha256:bbb"
"@
        [IO.File]::WriteAllText((Join-Path $codexDir 'config.toml'), $configToml, [Text.UTF8Encoding]::new($false))

        $unapproved = @(Get-CodexUnapprovedHooks -DestinationRoot $tempRoot)
        $unapproved.Count | Should Be 1
        $unapproved[0].Key | Should Be 'user_prompt_submit:1:0'
        $unapproved[0].Command | Should Be 'codegraph.cmd prompt-hook'
    }

    It 'tailors pending notices to affected targets and actual pending hooks' {
        $tempRoot = Join-Path $TestDrive 'pending-notices'
        $codexDir = Join-Path $tempRoot '.codex'
        New-Item -ItemType Directory -Force -Path $codexDir | Out-Null
        $hooksJson = @{
            hooks = @{
                UserPromptSubmit = @(
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'codegraph prompt-hook'; commandWindows = 'codegraph.cmd prompt-hook'; timeout = 60 }
                        )
                    }
                )
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText((Join-Path $codexDir 'hooks.json'), $hooksJson, [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText((Join-Path $codexDir 'config.toml'), "[hooks.state]`n", [Text.UTF8Encoding]::new($false))

        $cursorOnly = @(Get-EnvironmentPendingNotices -DestinationRoot $tempRoot -Targets @('Cursor') -PackageIds @('mcp.serena'))
        ($cursorOnly -join "`n") | Should Match 'Cursor を再起動'
        ($cursorOnly -join "`n") | Should Not Match '/hooks'

        $codexNotices = @(Get-EnvironmentPendingNotices -DestinationRoot $tempRoot -Targets @('Codex') -PackageIds @('mcp.codegraph'))
        ($codexNotices -join "`n") | Should Match 'Codex を再起動'
        ($codexNotices -join "`n") | Should Match 'Codex CLI'
        ($codexNotices -join "`n") | Should Match '/hooks'
        ($codexNotices -join "`n") | Should Match 'codegraph prompt-hook'

        # Target 未指定（空配列）かつ PackageIds 指定時は Antigravity も再起動案内に含まれること
        $allTargetNotices = @(Get-EnvironmentPendingNotices -DestinationRoot $tempRoot -Targets @() -PackageIds @('mcp.context7'))
        ($allTargetNotices -join "`n") | Should Match 'Antigravity'
        ($allTargetNotices -join "`n") | Should Match 'Codex'
        ($allTargetNotices -join "`n") | Should Match 'Cursor'
    }

    It 'includes Antigravity in restart checklist when Invoke-SkillManagerOperation runs without -Target' {
        $destinationRoot = Join-Path $TestDrive 'all-targets-checklist'
        $capturedTargets = [Collections.Generic.List[string]]::new()
        Mock -CommandName Get-EnvironmentPendingNotices -MockWith {
            foreach ($t in @($Targets)) { $capturedTargets.Add([string]$t) }
            return @()
        }
        Mock -CommandName Test-IsRealUserProfileRoot -MockWith { $true }

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.context7') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap -SkipCloseApps
        ($capturedTargets -contains 'Antigravity') | Should Be $true
        ($capturedTargets -contains 'Codex') | Should Be $true
        ($capturedTargets -contains 'Cursor') | Should Be $true
    }
}

Describe 'CodeGraph Codex prompt-hook lifecycle regressions' {
    It 'removes CodeGraph prompt-hook on Uninstall while preserving other Codex hooks and supports rollback' {
        $destinationRoot = Join-Path $TestDrive 'codex-codegraph-uninstall'
        $hooksPath = Join-Path $destinationRoot '.codex\hooks.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
        $initial = @{
            hooks = @{
                UserPromptSubmit = @(
                    @{
                        hooks = @(
                            @{ type = 'command'; command = 'context-mode hook --agent codex'; timeout = 5 }
                        )
                    }
                )
            }
        } | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($hooksPath, $initial, [Text.UTF8Encoding]::new($false))

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.codegraph') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup -SkipBootstrap

        $beforeUninstall = [IO.File]::ReadAllText($hooksPath)
        $beforeUninstall | Should Match 'codegraph\.cmd prompt-hook'

        # トランザクション単独でのロールバックが元の状態を復元できること
        $tx = New-SkillTransaction -DestinationRoot $destinationRoot
        try {
            $removed = Remove-CodeGraphCodexPromptHook -DestinationRoot $destinationRoot -Transaction $tx -BackupRoot (Join-Path $TestDrive 'bkp-cg-rollback') -BackupContext @{} -NoBackup
            $removed | Should Be $true
            [IO.File]::ReadAllText($hooksPath) | Should Not Match 'codegraph\.cmd prompt-hook'
            $errs = @(Restore-SkillTransaction -Transaction $tx)
            $errs.Count | Should Be 0
            [IO.File]::ReadAllText($hooksPath) | Should Be $beforeUninstall
        }
        finally {
            Remove-SkillTransaction -Transaction $tx
        }

        # Uninstall 時に codegraph.cmd prompt-hook のみ削除され context-mode フックが残ること
        Invoke-SkillManagerOperation -Action Uninstall -PackageIds @('mcp.codegraph') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -Target Codex -NoBackup -SkipBootstrap
        $afterUninstall = Get-Content -Raw -LiteralPath $hooksPath | ConvertFrom-Json
        $upsEntries = @($afterUninstall.hooks.UserPromptSubmit | ForEach-Object { @($_.hooks) })
        @($upsEntries | Where-Object { $_.command -eq 'context-mode hook --agent codex' }).Count | Should Be 1
        @($upsEntries | Where-Object { ($_.PSObject.Properties.Name -contains 'commandWindows') -and $_.commandWindows -eq 'codegraph.cmd prompt-hook' }).Count | Should Be 0
    }

    It 're-ensures CodeGraph prompt-hook on context-mode-only Reinstall only when mcp.codegraph is already installed' {
        $installedRoot = Join-Path $TestDrive 'codex-cm-reinstall-with-cg'
        $withoutCgRoot = Join-Path $TestDrive 'codex-cm-reinstall-without-cg'

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.codegraph', 'mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $installedRoot -Target Codex -NoBackup -SkipBootstrap
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $withoutCgRoot -Target Codex -NoBackup -SkipBootstrap

        Mock -CommandName Ensure-SkillPrerequisites -MockWith { }
        Mock -CommandName Invoke-ContextModeCodexSetup -MockWith {
            $hp = Join-Path $DestinationRoot '.codex\hooks.json'
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hp) | Out-Null
            $overwritten = @{
                hooks = @{
                    UserPromptSubmit = @(
                        @{
                            hooks = @(
                                @{ type = 'command'; command = 'context-mode hook --agent codex'; timeout = 5 }
                            )
                        }
                    )
                }
            } | ConvertTo-Json -Depth 10
            [IO.File]::WriteAllText($hp, $overwritten, [Text.UTF8Encoding]::new($false))
            return $true
        }

        # ケースA: mcp.codegraph 導入済み -> context-mode 単体 Reinstall 後も codegraph フックが復活する
        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $installedRoot -Target Codex -Force -NoBackup
        $hooksA = Get-Content -Raw -LiteralPath (Join-Path $installedRoot '.codex\hooks.json') | ConvertFrom-Json
        $entriesA = @($hooksA.hooks.UserPromptSubmit | ForEach-Object { @($_.hooks) })
        @($entriesA | Where-Object { $_.command -eq 'context-mode hook --agent codex' }).Count | Should Be 1
        @($entriesA | Where-Object { ($_.PSObject.Properties.Name -contains 'commandWindows') -and $_.commandWindows -eq 'codegraph.cmd prompt-hook' }).Count | Should Be 1

        # ケースB: mcp.codegraph 未導入 -> codegraph フックは勝手に追加されない
        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $withoutCgRoot -Target Codex -Force -NoBackup
        $hooksB = Get-Content -Raw -LiteralPath (Join-Path $withoutCgRoot '.codex\hooks.json') | ConvertFrom-Json
        $entriesB = @($hooksB.hooks.UserPromptSubmit | ForEach-Object { @($_.hooks) })
        @($entriesB | Where-Object { $_.command -eq 'context-mode hook --agent codex' }).Count | Should Be 1
        @($entriesB | Where-Object { ($_.PSObject.Properties.Name -contains 'commandWindows') -and $_.commandWindows -eq 'codegraph.cmd prompt-hook' }).Count | Should Be 0
    }

    It 're-ensures CodeGraph prompt-hook even when context-mode setup fails and returns false' {
        $installedRoot = Join-Path $TestDrive 'codex-cm-setup-fail-reensure'
        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.codegraph', 'mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $installedRoot -Target Codex -NoBackup -SkipBootstrap

        Mock -CommandName Ensure-SkillPrerequisites -MockWith { }
        Mock -CommandName Invoke-ContextModeCodexSetup -MockWith {
            $hp = Join-Path $DestinationRoot '.codex\hooks.json'
            $overwritten = @{
                hooks = @{
                    UserPromptSubmit = @(
                        @{
                            hooks = @(
                                @{ type = 'command'; command = 'context-mode hook --agent codex'; timeout = 5 }
                            )
                        }
                    )
                }
            } | ConvertTo-Json -Depth 10
            [IO.File]::WriteAllText($hp, $overwritten, [Text.UTF8Encoding]::new($false))
            return $false
        }

        Invoke-SkillManagerOperation -Action Reinstall -PackageIds @('mcp.context-mode') -RepositoryRoot $repositoryRoot -DestinationRoot $installedRoot -Target Codex -Force -NoBackup
        $hooks = Get-Content -Raw -LiteralPath (Join-Path $installedRoot '.codex\hooks.json') | ConvertFrom-Json
        $entries = @($hooks.hooks.UserPromptSubmit | ForEach-Object { @($_.hooks) })
        @($entries | Where-Object { $_.command -eq 'context-mode hook --agent codex' }).Count | Should Be 1
        @($entries | Where-Object { ($_.PSObject.Properties.Name -contains 'commandWindows') -and $_.commandWindows -eq 'codegraph.cmd prompt-hook' }).Count | Should Be 1
    }

    It 'rolls back hooks.json when Invoke-EnsureCodeGraphCodexHookSafely fails mid-write' {
        $destinationRoot = Join-Path $TestDrive 'codex-safe-hook-rollback'
        $hooksPath = Join-Path $destinationRoot '.codex\hooks.json'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $hooksPath) | Out-Null
        $original = (@{ hooks = @{ UserPromptSubmit = @(@{ hooks = @(@{ type = 'command'; command = 'keep-me'; timeout = 5 }) }) } } | ConvertTo-Json -Depth 10)
        [IO.File]::WriteAllText($hooksPath, $original, [Text.UTF8Encoding]::new($false))

        Mock -CommandName Ensure-CodeGraphCodexPromptHook -MockWith {
            $hp = Join-Path $DestinationRoot '.codex\hooks.json'
            Save-SkillTransactionPath -Transaction $Transaction -Path $hp
            [IO.File]::WriteAllText($hp, '{broken', [Text.UTF8Encoding]::new($false))
            throw 'boom'
        }

        $threw = $false
        try {
            Invoke-EnsureCodeGraphCodexHookSafely -DestinationRoot $destinationRoot -BackupRoot (Join-Path $TestDrive 'bkp-safe-rb') -BackupContext @{} -NoBackup
        }
        catch {
            $threw = $true
        }
        $threw | Should Be $true
        [IO.File]::ReadAllText($hooksPath) | Should Be $original
    }
}

Describe 'Invoke-ContextModeCodexSetup failure rollback' {
    It 'restores config.toml and hooks.json when context-mode setup exits non-zero' {
        $destinationRoot = Join-Path $TestDrive 'codex-cm-setup-restore'
        $codexDir = Join-Path $destinationRoot '.codex'
        New-Item -ItemType Directory -Force -Path $codexDir | Out-Null
        $configPath = Join-Path $codexDir 'config.toml'
        $hooksPath = Join-Path $codexDir 'hooks.json'
        $originalConfig = "model = `"original`"`n"
        $originalHooks = (@{ hooks = @{ UserPromptSubmit = @(@{ hooks = @(@{ type = 'command'; command = 'codegraph prompt-hook'; commandWindows = 'codegraph.cmd prompt-hook'; timeout = 60 }) }) } } | ConvertTo-Json -Depth 10)
        [IO.File]::WriteAllText($configPath, $originalConfig, [Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($hooksPath, $originalHooks, [Text.UTF8Encoding]::new($false))

        Mock -CommandName Test-IsRealUserProfileRoot -MockWith { $true }
        Mock -CommandName Test-SkillCommandAvailable -MockWith { $true }
        Mock -CommandName Get-SkillCommandVersion -MockWith { [version]'24.24.0' }

        $fakeBin = Join-Path $TestDrive 'fake-cm-bin'
        New-Item -ItemType Directory -Force -Path $fakeBin | Out-Null
        $fakeCmScript = @'
[IO.File]::WriteAllText($env:AI_SKILLS_TEST_CONFIG_PATH, "model = `"corrupted`"`n", [Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText($env:AI_SKILLS_TEST_HOOKS_PATH, '{"hooks":{}}', [Text.UTF8Encoding]::new($false))
Write-Output 'simulated failure'
exit 1
'@
        [IO.File]::WriteAllText((Join-Path $fakeBin 'context-mode.ps1'), $fakeCmScript, [Text.UTF8Encoding]::new($false))

        $oldPath = $env:PATH
        $oldCfgEnv = $env:AI_SKILLS_TEST_CONFIG_PATH
        $oldHooksEnv = $env:AI_SKILLS_TEST_HOOKS_PATH
        $notices = [Collections.Generic.List[string]]::new()
        try {
            $env:PATH = $fakeBin + [IO.Path]::PathSeparator + $oldPath
            $env:AI_SKILLS_TEST_CONFIG_PATH = $configPath
            $env:AI_SKILLS_TEST_HOOKS_PATH = $hooksPath
            $ok = Invoke-ContextModeCodexSetup -DestinationRoot $destinationRoot -BackupRoot (Join-Path $TestDrive 'bkp-cm-rb') -BackupContext @{} -NoBackup -Notices $notices
        }
        finally {
            $env:PATH = $oldPath
            $env:AI_SKILLS_TEST_CONFIG_PATH = $oldCfgEnv
            $env:AI_SKILLS_TEST_HOOKS_PATH = $oldHooksEnv
        }

        $ok | Should Be $false
        [IO.File]::ReadAllText($configPath) | Should Be $originalConfig
        [IO.File]::ReadAllText($hooksPath) | Should Be $originalHooks
        ($notices -join "`n") | Should Match '終了コード 1'
        ($notices -join "`n") | Should Match '復元しました'
    }
}
