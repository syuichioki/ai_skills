$scriptPath = Join-Path $PSScriptRoot '..\scripts\Invoke-CursorDelegate.ps1'

$guidanceHelperPath = Join-Path $PSScriptRoot '..\..\..\..\scripts\Private\CursorGuidance.ps1'
. $guidanceHelperPath

Describe 'Invoke-CursorDelegate wrapper' {
    It 'PowerShell構文を解析できる' {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)

        $errors.Count | Should Be 0
    }

    It '既存互換のPlanPathと進捗テストモードを公開する' {
        $command = Get-Command -Name $scriptPath

        ($command.Parameters.Keys -contains 'BriefPath') | Should Be $true
        ($command.Parameters['BriefPath'].Aliases -contains 'PlanPath') | Should Be $true
        ($command.Parameters.Keys -contains 'ProgressTestMode') | Should Be $true
        ($command.Parameters.Keys -contains 'ListModels') | Should Be $true
        ($command.Parameters.Keys -contains 'IsolationMode') | Should Be $true
        ($command.Parameters.Keys -contains 'IdleTimeoutSeconds') | Should Be $true
    }

    It '権限モードと既存の権限スイッチを公開する' {
        $command = Get-Command -Name $scriptPath
        $content = Get-Content -LiteralPath $scriptPath -Raw

        ($command.Parameters.Keys -contains 'PermissionMode') | Should Be $true
        ($command.Parameters.Keys -contains 'Force') | Should Be $true
        ($command.Parameters.Keys -contains 'DisableSandbox') | Should Be $true
        $content | Should Match '\[string\]\$PermissionMode = ''trusted'''
        $content | Should Match '\$arguments.Add\(''--sandbox-enabled''\)'
        $content | Should Match '\$arguments.Add\(''--disable-sandbox''\)'
    }
}

Describe 'Cursor guidance merge' {
    $source = @'
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->
## Codex委譲モード
managed guidance
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->
'@

    It 'グローバルファイルがない場合は委譲ブロックを作成する' {
        $result = Get-CursorGuidanceMergeResult -SourceContent $source -DestinationExists $false

        $result.Action | Should Be 'Create'
        $result.Content | Should Match 'managed guidance'
    }

    It '既存の通常ルールを保持して委譲ブロックを追加する' {
        $result = Get-CursorGuidanceMergeResult -SourceContent $source -ExistingContent "# Personal rules`nKeep this." -DestinationExists $true

        $result.Action | Should Be 'Append'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Match 'managed guidance'
    }

    It 'マーカー付きの委譲ブロックだけを置換する' {
        $existing = "# Personal rules`n<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->`nold guidance`n<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->`n# Tail"
        $result = Get-CursorGuidanceMergeResult -SourceContent $source -ExistingContent $existing -DestinationExists $true

        $result.Action | Should Be 'Replace'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Not Match 'old guidance'
        $result.Content | Should Match 'managed guidance'
        $result.Content | Should Match '# Tail'
    }

    It 'マーカーなしの既存Codex委譲モードは変更しない' {
        $result = Get-CursorGuidanceMergeResult -SourceContent $source -ExistingContent "# Personal rules`n## Codex委譲モード`ncustom guidance" -DestinationExists $true

        $result.Action | Should Be 'Skip'
        $result.Content | Should Be $null
    }

    It '片側だけのマーカーを破損状態として拒否する' {
        $threw = $false
        try {
            Get-CursorGuidanceMergeResult -SourceContent $source -ExistingContent '<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->' -DestinationExists $true | Out-Null
        }
        catch {
            $threw = $true
        }

        $threw | Should Be $true
    }
}

Describe 'Codex cursor delegation guidance merge' {
    $source = @'
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->
## Cursor への実装委譲
managed Codex guidance
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->
'@

    It 'グローバルファイルがない場合はCodex委譲ブロックを作成する' {
        $result = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -DestinationExists $false

        $result.Action | Should Be 'Create'
        $result.Content | Should Match 'managed Codex guidance'
    }

    It '既存の通常ルールを保持してCodex委譲ブロックを追加する' {
        $result = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -ExistingContent "# Personal rules`nKeep this." -DestinationExists $true

        $result.Action | Should Be 'Append'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Match 'managed Codex guidance'
    }

    It 'マーカー付きのCodex委譲ブロックだけを置換する' {
        $existing = "# Personal rules`n<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->`nold guidance`n<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->`n# Tail"
        $result = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -ExistingContent $existing -DestinationExists $true

        $result.Action | Should Be 'Replace'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Not Match 'old guidance'
        $result.Content | Should Match 'managed Codex guidance'
        $result.Content | Should Match '# Tail'
    }

    It 'マーカーなしの既存Cursor implementation delegation節を移行する' {
        $existing = "# Personal rules`n## Cursor implementation delegation`nlegacy guidance`n## Other rules`nKeep this."
        $result = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -ExistingContent $existing -DestinationExists $true

        $result.Action | Should Be 'Migrate'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Not Match 'legacy guidance'
        $result.Content | Should Match 'managed Codex guidance'
        $result.Content | Should Match '## Other rules'
    }

    It 'レガシー委譲節の下位見出しは移行対象に含め、後続の上位見出しは保持する' {
        $existing = "# Personal rules`n## Cursor implementation delegation`n### Legacy subsection`nlegacy guidance`n# Top-level rules`nKeep this."
        $result = Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -ExistingContent $existing -DestinationExists $true

        $result.Action | Should Be 'Migrate'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Not Match 'Legacy subsection'
        $result.Content | Should Not Match 'legacy guidance'
        $result.Content | Should Match 'managed Codex guidance'
        $result.Content | Should Match '# Top-level rules'
        $result.Content | Should Match 'Keep this.'
    }

    It '片側だけのCodex委譲マーカーを破損状態として拒否する' {
        $threw = $false
        try {
            Get-CodexCursorDelegationGuidanceMergeResult -SourceContent $source -ExistingContent '<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->' -DestinationExists $true | Out-Null
        }
        catch {
            $threw = $true
        }

        $threw | Should Be $true
    }
}

Describe 'WPF guidance merge' {
    $codexSource = @'
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->
delegation guidance
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->
<!-- AI_SKILLS_WPF_CODEX_RULES_START -->
## WPF Application Guidelines
wpf Codex guidance
<!-- AI_SKILLS_WPF_CODEX_RULES_END -->
'@

    $cursorSource = @'
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->
delegated mode guidance
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->
<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->
## WPF Development
wpf Cursor guidance
<!-- AI_SKILLS_WPF_CURSOR_RULES_END -->
'@

    It 'Codex側は複数ブロックからWPFブロックだけを作成する' {
        $result = Get-WpfCodexGuidanceMergeResult -SourceContent $codexSource -DestinationExists $false

        $result.Action | Should Be 'Create'
        $result.Content | Should Match 'wpf Codex guidance'
        $result.Content | Should Not Match 'delegation guidance'
    }

    It 'Cursor側は既存ルールを保持してWPFブロックを追加する' {
        $result = Get-WpfCursorGuidanceMergeResult -SourceContent $cursorSource -ExistingContent "# Personal rules`nKeep this." -DestinationExists $true

        $result.Action | Should Be 'Append'
        $result.Content | Should Match 'Personal rules'
        $result.Content | Should Match 'wpf Cursor guidance'
    }

    It 'マーカー付きWPFブロックだけを置換する' {
        $existing = "# Personal rules`n<!-- AI_SKILLS_WPF_CODEX_RULES_START -->`nold WPF guidance`n<!-- AI_SKILLS_WPF_CODEX_RULES_END -->`n# Tail"
        $result = Get-WpfCodexGuidanceMergeResult -SourceContent $codexSource -ExistingContent $existing -DestinationExists $true

        $result.Action | Should Be 'Replace'
        $result.Content | Should Not Match 'old WPF guidance'
        $result.Content | Should Match 'wpf Codex guidance'
        $result.Content | Should Match '# Tail'
    }

    It '片側だけのWPFマーカーを破損状態として拒否する' {
        $threw = $false
        try {
            Get-WpfCursorGuidanceMergeResult -SourceContent $cursorSource -ExistingContent '<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->' -DestinationExists $true | Out-Null
        }
        catch {
            $threw = $true
        }

        $threw | Should Be $true
    }

    It 'Git隔離と初回ログ前の二倍timeoutをCLIへ渡す' {
        $content = Get-Content -LiteralPath $scriptPath -Raw

        $content | Should Match "'--isolation-mode'"
        $content | Should Match "'--idle-timeout-seconds'"
    }
}

Describe 'Cursor delegation finalizer contract' {
    $finalizerPath = Join-Path $PSScriptRoot '..\scripts\Complete-CursorDelegation.ps1'

    It 'Codex承認、allowed path、local commit、cherry-pick、cleanupを要求する' {
        $content = Get-Content -LiteralPath $finalizerPath -Raw

        $content | Should Match '\[switch\]\$Approve'
        $content | Should Match 'UNEXPECTED_FILES'
        $content | Should Match 'local checkpoint commit'
        $content | Should Match 'cherry-pick'
        $content | Should Match "worktree', 'remove"
        $content | Should Not Match 'git .*push'
    }

    It '承認済み変更をlocal checkpointとして統合し、成功後だけworktreeを削除する' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('cursor-finalizer-' + [guid]::NewGuid().ToString('N'))
        $root = Join-Path $base 'repository'
        $artifact = Join-Path $base 'artifact'
        $worktree = Join-Path $artifact 'worktree'
        try {
            New-Item -ItemType Directory -Path $root, $artifact -Force | Out-Null
            $runGit = {
                param([string[]]$Arguments)
                $output = @(& git -C $root @Arguments 2>&1)
                if ($LASTEXITCODE -ne 0) { throw "git failed: $($output -join [Environment]::NewLine)" }
                $output -join [Environment]::NewLine
            }

            & $runGit @('init', '--initial-branch', 'main') | Out-Null
            & $runGit @('config', 'user.email', 'cursor-finalizer-tests@example.invalid') | Out-Null
            & $runGit @('config', 'user.name', 'Cursor Finalizer Tests') | Out-Null
            Set-Content -LiteralPath (Join-Path $root 'tracked.txt') -Value 'baseline' -NoNewline
            & $runGit @('add', 'tracked.txt') | Out-Null
            & $runGit @('commit', '-m', 'baseline') | Out-Null
            New-Item -ItemType Directory -Path $artifact -Force | Out-Null
            & $runGit @('worktree', 'add', '--detach', $worktree, 'HEAD') | Out-Null
            Set-Content -LiteralPath (Join-Path $worktree 'tracked.txt') -Value 'delegated' -NoNewline

            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $root
                effectiveWorkspace = $worktree
                baselineHead = (& $runGit @('rev-parse', 'HEAD')).Trim()
                baselineBranch = 'main'
                delegatedWorktree = $worktree
                primaryWasClean = $true
                isolationMode = 'GitWorktree'
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $result = & $finalizerPath -ArtifactPath $artifact -AllowedPath @('tracked.txt') -CommitMessage 'codex delegation: finalizer-test' -Approve 2>&1

            ($result -join [Environment]::NewLine) | Should Match 'INTEGRATED commit='
            (Test-Path -LiteralPath $worktree) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $root 'tracked.txt') -Raw).Trim() | Should Be 'delegated'
            (Get-Content -LiteralPath (Join-Path $artifact 'integration-result.json') -Raw) | Should Match 'Integrated'
            (Get-Content -LiteralPath (Join-Path $artifact 'accepted-commit.txt') -Raw).Trim().Length | Should BeGreaterThan 10
        }
        finally {
            if (Test-Path -LiteralPath $base) {
                Get-ChildItem -LiteralPath $base -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.IsReadOnly = $false }
                Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe 'Cursor delegation abandon contract' {
    $abandonPath = Join-Path $PSScriptRoot '..\scripts\Abandon-CursorDelegation.ps1'

    It '承認、理由、監査出力、強制worktree削除を要求する' {
        $content = Get-Content -LiteralPath $abandonPath -Raw

        $content | Should Match '\[switch\]\$ApproveDiscard'
        $content | Should Match 'abandon-audit\.json'
        $content | Should Match "worktree', 'remove', '--force"
        $content | Should Match "'Abandoned'"
        $content | Should Not Match 'git .*push'
        $content | Should Not Match 'worktree prune'
    }

    It '明示承認がない場合は破棄を拒否する' {
        $threw = $false
        try {
            & $abandonPath -ArtifactPath $TestDrive -Reason 'approval test' -ApproveDiscard:$false 2>&1 | Out-Null
        }
        catch {
            $threw = $true
            $_.Exception.Message | Should Match 'APPROVAL_REQUIRED'
        }

        $threw | Should Be $true
    }

    It 'primary自身またはartifact外のworktreeを拒否する' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('cursor-abandon-path-' + [guid]::NewGuid().ToString('N'))
        $primary = Join-Path $base 'repository'
        $artifact = Join-Path $base 'artifact'
        try {
            New-Item -ItemType Directory -Path $primary, $artifact -Force | Out-Null
            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $primary
                delegatedWorktree = $primary
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $selfError = $null
            try {
                & $abandonPath -ArtifactPath $artifact -Reason 'self path test' -ApproveDiscard 2>&1 | Out-Null
            }
            catch {
                $selfError = $_.Exception.Message
            }
            $selfError | Should Match 'DELEGATED_PATH_NOT_DISTINCT'

            $outside = Join-Path $base 'outside-worktree'
            New-Item -ItemType Directory -Path $outside -Force | Out-Null
            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $primary
                delegatedWorktree = $outside
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $outsideError = $null
            try {
                & $abandonPath -ArtifactPath $artifact -Reason 'outside path test' -ApproveDiscard 2>&1 | Out-Null
            }
            catch {
                $outsideError = $_.Exception.Message
            }
            $outsideError | Should Match 'WORKTREE_NOT_ARTIFACT_OWNED'
        }
        finally {
            if (Test-Path -LiteralPath $base) {
                Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'Git未登録のartifact worktreeを拒否する' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('cursor-abandon-unregistered-' + [guid]::NewGuid().ToString('N'))
        $primary = Join-Path $base 'repository'
        $artifact = Join-Path $base 'artifact'
        $worktree = Join-Path $artifact 'worktree'
        try {
            New-Item -ItemType Directory -Path $primary, $worktree -Force | Out-Null
            & git -C $primary init --initial-branch main 2>&1 | Out-Null
            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $primary
                delegatedWorktree = $worktree
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $registrationError = $null
            try {
                & $abandonPath -ArtifactPath $artifact -Reason 'unregistered test' -ApproveDiscard 2>&1 | Out-Null
            }
            catch {
                $registrationError = $_.Exception.Message
            }

            $registrationError | Should Match 'WORKTREE_NOT_REGISTERED'
            (Test-Path -LiteralPath $worktree) | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $base) {
                Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'dirty delegated worktreeを監査して破棄し、primaryを変更しない' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('cursor-abandon-' + [guid]::NewGuid().ToString('N'))
        $root = Join-Path $base 'repository'
        $artifact = Join-Path $base 'artifact'
        $worktree = Join-Path $artifact 'worktree'
        try {
            New-Item -ItemType Directory -Path $root, $artifact -Force | Out-Null
            $runGit = {
                param([string[]]$Arguments)
                $output = @(& git -C $root @Arguments 2>&1)
                if ($LASTEXITCODE -ne 0) { throw "git failed: $($output -join [Environment]::NewLine)" }
                $output -join [Environment]::NewLine
            }

            & $runGit @('init', '--initial-branch', 'main') | Out-Null
            & $runGit @('config', 'user.email', 'cursor-abandon-tests@example.invalid') | Out-Null
            & $runGit @('config', 'user.name', 'Cursor Abandon Tests') | Out-Null
            Set-Content -LiteralPath (Join-Path $root 'tracked.txt') -Value 'baseline' -NoNewline
            & $runGit @('add', 'tracked.txt') | Out-Null
            & $runGit @('commit', '-m', 'baseline') | Out-Null
            & $runGit @('worktree', 'add', '--detach', $worktree, 'HEAD') | Out-Null
            Set-Content -LiteralPath (Join-Path $worktree 'tracked.txt') -Value 'dirty delegated' -NoNewline

            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $root
                effectiveWorkspace = $worktree
                baselineHead = (& $runGit @('rev-parse', 'HEAD')).Trim()
                baselineBranch = 'main'
                delegatedWorktree = $worktree
                primaryWasClean = $true
                isolationMode = 'GitWorktree'
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $result = & $abandonPath -ArtifactPath $artifact -Reason 'failed delegation test abandon' -ApproveDiscard 2>&1

            ($result -join [Environment]::NewLine) | Should Match 'ABANDONED worktree='
            (Test-Path -LiteralPath $worktree) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $root 'tracked.txt') -Raw).Trim() | Should Be 'baseline'
            (Get-Content -LiteralPath (Join-Path $artifact 'integration-result.json') -Raw) | Should Match 'Abandoned'
            (Test-Path -LiteralPath (Join-Path $artifact 'abandon-audit.json')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $artifact 'abandon-status.txt')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $artifact 'abandon-diff.stat.txt')) | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $base) {
                Get-ChildItem -LiteralPath $base -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.IsReadOnly = $false }
                Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'worktreeが存在しない場合は破棄せず診断を返す' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('cursor-abandon-missing-' + [guid]::NewGuid().ToString('N'))
        $root = Join-Path $base 'repository'
        $artifact = Join-Path $base 'artifact'
        $worktree = Join-Path $artifact 'worktree'
        try {
            New-Item -ItemType Directory -Path $root, $artifact -Force | Out-Null
            & git -C $root init --initial-branch main 2>&1 | Out-Null
            & git -C $root config user.email 'cursor-abandon-tests@example.invalid' 2>&1 | Out-Null
            & git -C $root config user.name 'Cursor Abandon Tests' 2>&1 | Out-Null

            [ordered]@{
                repositoryKind = 'Git'
                primaryWorkspace = $root
                effectiveWorkspace = $worktree
                delegatedWorktree = $worktree
                isolationMode = 'GitWorktree'
            } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'delegation-repository-state.json')

            $threw = $false
            try {
                & $abandonPath -ArtifactPath $artifact -Reason 'missing worktree' -ApproveDiscard 2>&1 | Out-Null
            }
            catch {
                $threw = $true
                $_.Exception.Message | Should Match 'WORKTREE_NOT_FOUND'
            }

            $threw | Should Be $true
            (Test-Path -LiteralPath $artifact) | Should Be $true
        }
        finally {
            if (Test-Path -LiteralPath $base) {
                Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe 'Cursor delegation repository state contract' {
    It 'C#が書き込むrepositoryKind文字列をfinalizerが受け入れる' {
        $json = @'
{
  "RepositoryKind": "Git",
  "PrimaryWorkspace": "C:\\repo",
  "EffectiveWorkspace": "C:\\artifact\\worktree",
  "DelegatedWorktree": "C:\\artifact\\worktree",
  "IsolationMode": "GitWorktree"
}
'@
        $state = $json | ConvertFrom-Json
        [string]$state.repositoryKind | Should Be 'Git'
    }
}

Describe 'Visual design delegation contract' {
    $skillPath = Join-Path $PSScriptRoot '..\SKILL.md'
    $codexGuidancePath = Join-Path $PSScriptRoot '..\..\..\..\.codex\AGENTS.md'
    $cursorGuidancePath = Join-Path $PSScriptRoot '..\..\..\..\.cursor\AGENTS.md'

    It 'SkillはUI向けの視覚Briefと反復検証を定義する' {
        $content = Get-Content -LiteralPath $skillPath -Raw

        $content | Should Match 'Visual Design Brief'
        $content | Should Match 'Visual Verification'
        $content | Should Match 'up to three focused visual refinement passes'
        $content | Should Match 'wpf-polish'
        $content | Should Match 'absolute paths for local reference images'
    }

    It 'Codex側の委譲ガイダンスは視覚設計をCursorへ委譲できる' {
        $content = Get-Content -LiteralPath $codexGuidancePath -Raw

        $content | Should Match 'Visual Design Brief'
        $content | Should Match 'Visual Verification'
        $content | Should Match 'Cursor may decide layout, spacing, colors, typography'
        $content | Should Match 'visual changes and screenshots for UI tasks'
    }

    It 'Cursor側の委譲ガイダンスはUIの視覚反復を要求する' {
        $content = Get-Content -LiteralPath $cursorGuidancePath -Raw

        $content | Should Match 'Visual Design Brief'
        $content | Should Match 'up to three focused visual refinement passes'
        $content | Should Match 'screenshot or execution view'
    }
}
