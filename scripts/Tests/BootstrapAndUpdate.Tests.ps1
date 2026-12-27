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

        Invoke-SkillManagerOperation -Action Install -PackageIds @('mcp.context7') -RepositoryRoot $repositoryRoot -DestinationRoot $destinationRoot -NoBackup -SkipBootstrap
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
