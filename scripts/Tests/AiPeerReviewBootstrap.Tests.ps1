$repositoryRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repositoryRoot 'scripts/Private/SkillManager.ps1')


Describe 'External AI review CLI authentication status' {
    It 'interprets a missing Antigravity login without opening a terminal on an unrelated status failure' {
        Mock Invoke-AiPeerReviewStatus {
            switch ($Executable) {
                'unsigned-agy.exe' { @{ ExitCode = 1; Output = ''; Error = 'Authentication required' } }
                'offline-agy.exe' { @{ ExitCode = 1; Output = ''; Error = 'Network timed out' } }
                'signed-in-agy.exe' { @{ ExitCode = 0; Output = '{"usage":[]}'; Error = '' } }
            }
        }
        Get-AiPeerReviewAuthenticationState -Reviewer Antigravity -Executable 'unsigned-agy.exe' | Should Be 'Required'
        Get-AiPeerReviewAuthenticationState -Reviewer Antigravity -Executable 'offline-agy.exe' | Should Be 'Unknown'
        Get-AiPeerReviewAuthenticationState -Reviewer Antigravity -Executable 'signed-in-agy.exe' | Should Be 'Authenticated'
    }
}

Describe 'External AI review CLI setup' {
    It 'runs downloaded PowerShell installers with the three official URLs' {
        Mock Invoke-WebRequest { [IO.File]::WriteAllText($OutFile, 'exit 0') }

        Install-AiPeerReviewCli -Reviewer Codex
        Install-AiPeerReviewCli -Reviewer Cursor
        Install-AiPeerReviewCli -Reviewer Antigravity

        Assert-MockCalled Invoke-WebRequest -Exactly 1 -Scope It -ParameterFilter { $Uri -eq 'https://chatgpt.com/codex/install.ps1' }
        Assert-MockCalled Invoke-WebRequest -Exactly 1 -Scope It -ParameterFilter { $Uri -eq 'https://cursor.com/install?win32=true' }
        Assert-MockCalled Invoke-WebRequest -Exactly 1 -Scope It -ParameterFilter { $Uri -eq 'https://antigravity.google/cli/install.ps1' }
    }

    It 'uses the official installer only when the selected CLI is missing' {
        Mock Find-AiPeerReviewCli {
            if (Test-Path -LiteralPath (Join-Path $TestDrive "$Reviewer.exe")) { Join-Path $TestDrive "$Reviewer.exe" }
        }
        Mock Install-AiPeerReviewCli { [IO.File]::WriteAllText((Join-Path $TestDrive "$Reviewer.exe"), '') }

        foreach ($reviewer in @('Codex', 'Cursor', 'Antigravity')) {
            Initialize-AiPeerReviewCli -Reviewer $reviewer | Should Be (Join-Path $TestDrive "$reviewer.exe")
            Initialize-AiPeerReviewCli -Reviewer $reviewer | Should Be (Join-Path $TestDrive "$reviewer.exe")
        }
        Assert-MockCalled Install-AiPeerReviewCli -Exactly 3 -Scope It
    }

    It 'launches native login only when required and displays the authentication instruction' {
        Mock Start-Process {}
        Mock Write-Host {}
        Mock Get-AiPeerReviewAuthenticationState { 'Required' }

        Request-AiPeerReviewAuthentication -Reviewer Codex -Executable 'C:\Program Files\Codex\codex.exe'
        Request-AiPeerReviewAuthentication -Reviewer Cursor -Executable 'C:\Program Files\Cursor\agent.ps1'
        Request-AiPeerReviewAuthentication -Reviewer Antigravity -Executable 'C:\Program Files\agy\agy.exe'
        Request-AiPeerReviewAuthentication -Reviewer Cursor -Executable 'C:\Program Files\Cursor\agent.ps1' -NonInteractive

        Assert-MockCalled Start-Process -Exactly 3 -Scope It -ParameterFilter { $WindowStyle -eq 'Normal' }
        Assert-MockCalled Start-Process -Exactly 1 -Scope It -ParameterFilter { $FilePath -like '*agy.exe' -and $ArgumentList -contains 'acp --login' }
        Assert-MockCalled Write-Host -Exactly 1 -Scope It -ParameterFilter { "$Object" -match 'Cursor CLI の認証を行ってください' }

        Mock Get-AiPeerReviewAuthenticationState { 'Authenticated' }
        Request-AiPeerReviewAuthentication -Reviewer Codex -Executable 'C:\Program Files\Codex\codex.exe'
        Assert-MockCalled Start-Process -Exactly 3 -Scope It
    }
    It 'prepares the reviewer on install and defers login until its setting has been written' {
        Mock Publish-AiRunnerTools {
            New-Item -ItemType Directory -Force -Path $Destination | Out-Null
            [IO.File]::WriteAllText((Join-Path $Destination 'AiRunner.Cli.exe'), 'fake-cli')
            [IO.File]::WriteAllText((Join-Path $Destination 'AiRunner.Progress.exe'), 'fake-viewer')
            $entries = @(Get-ChildItem -LiteralPath $Destination -File | ForEach-Object { [pscustomobject]@{ Path = $_.Name; Sha256 = Get-FileSha256 $_.FullName } })
            [pscustomobject]@{ Version = 1; ComponentId = $Component.Id; Files = $entries } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Destination '.ai-skills-manifest.json') -Encoding utf8
        }
        $install = @{
            PackageIds = @('ai.peer-review'); RepositoryRoot = $repositoryRoot
            DestinationRoot = (Join-Path $TestDrive 'bootstrap-profile'); Target = 'Codex'; Reviewer = 'Cursor'; NoBackup = $true
        }
        Mock Initialize-AiPeerReviewCli { 'C:\Program Files\Cursor\agent.ps1' }
        Mock Request-AiPeerReviewAuthentication {
            $path = Join-Path $TestDrive 'bootstrap-profile/.codex/skills/ai-peer-review/reviewer.txt'
            [IO.File]::ReadAllText($path) | Should Be $Reviewer
        }

        Invoke-SkillManagerOperation @install -Action Install -WhatIf
        Assert-MockCalled Initialize-AiPeerReviewCli -Exactly 0 -Scope It
        Assert-MockCalled Request-AiPeerReviewAuthentication -Exactly 0 -Scope It
        Invoke-SkillManagerOperation @install -Action Install
        Invoke-SkillManagerOperation @install -Action Reinstall -NonInteractive
        Assert-MockCalled Initialize-AiPeerReviewCli -Exactly 2 -Scope It -ParameterFilter { $Reviewer -eq 'Cursor' }
        Assert-MockCalled Request-AiPeerReviewAuthentication -Exactly 2 -Scope It -ParameterFilter { $Reviewer -eq 'Cursor' }
        Assert-MockCalled Request-AiPeerReviewAuthentication -Exactly 1 -Scope It -ParameterFilter { $NonInteractive }
    }

    It 'prepares a shared reviewer once per multi-target install' {
        Mock Publish-AiRunnerTools {
            New-Item -ItemType Directory -Force -Path $Destination | Out-Null
            [IO.File]::WriteAllText((Join-Path $Destination 'AiRunner.Cli.exe'), 'fake-cli')
            [IO.File]::WriteAllText((Join-Path $Destination 'AiRunner.Progress.exe'), 'fake-viewer')
            $entries = @(Get-ChildItem -LiteralPath $Destination -File | ForEach-Object { [pscustomobject]@{ Path = $_.Name; Sha256 = Get-FileSha256 $_.FullName } })
            [pscustomobject]@{ Version = 1; ComponentId = $Component.Id; Files = $entries } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Destination '.ai-skills-manifest.json') -Encoding utf8
        }
        Mock Initialize-AiPeerReviewCli { 'C:\Program Files\Cursor\agent.ps1' }
        Mock Request-AiPeerReviewAuthentication {}
        $targetChanges = [pscustomobject]@{
            Items = @(
                foreach ($target in @('Codex', 'Antigravity')) {
                    [pscustomobject]@{
                        Target = $target
                        Changes = [pscustomobject]@{ InstallIds = @('ai.peer-review'); ReinstallIds = @(); UninstallIds = @() }
                    }
                }
            )
        }
        $profile = Join-Path $TestDrive 'shared-bootstrap-profile'
        Invoke-SkillSelectionChanges -TargetChanges $targetChanges -RepositoryRoot $repositoryRoot -DestinationRoot $profile -Reviewers @{ Codex = 'Cursor'; Antigravity = 'Cursor' } -NoBackup
        Assert-MockCalled Initialize-AiPeerReviewCli -Exactly 1 -Scope It
        Assert-MockCalled Request-AiPeerReviewAuthentication -Exactly 1 -Scope It
        [IO.File]::ReadAllText((Join-Path $profile '.codex/skills/ai-peer-review/reviewer.txt')) | Should Be 'Cursor'
        [IO.File]::ReadAllText((Join-Path $profile '.gemini/config/skills/ai-peer-review/reviewer.txt')) | Should Be 'Cursor'
    }

    It 'passes -ExecutionPolicy Bypass when running .ps1 CLI shims' {
        $command = Get-AiPeerReviewCommandLine -Executable 'C:\Program Files\Cursor\cursor-agent.ps1' -Arguments @('status', '--format', 'json')
        $command.Arguments | Should Match '-ExecutionPolicy Bypass'
        $command.Arguments | Should Match '-File "C:\\Program Files\\Cursor\\cursor-agent\.ps1"'
    }
}
