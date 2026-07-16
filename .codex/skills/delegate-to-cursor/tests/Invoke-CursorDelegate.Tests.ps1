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
