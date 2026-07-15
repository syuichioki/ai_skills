$scriptPath = Join-Path $PSScriptRoot '..\scripts\Invoke-CursorDelegate.ps1'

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
}
