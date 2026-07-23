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
