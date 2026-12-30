Describe 'Pester subprocess result validation' {
    It 'returns failure for a test file with no tests' {
        $fixture = Join-Path $TestDrive 'empty.Tests.ps1'
        Set-Content -LiteralPath $fixture -Value '# deliberately empty'
        $runner = Join-Path $PSScriptRoot '../Invoke-PesterSuite.ps1'
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $null = & $pwsh -NoProfile -NonInteractive -File $runner -Path $fixture 2>&1
        $LASTEXITCODE | Should Be 1
    }
    It 'returns failure for failed assertions' {
        $fixture = Join-Path $TestDrive 'failed.Tests.ps1'
        Set-Content -LiteralPath $fixture -Value "Describe 'fixture' { It 'fails' { 1 | Should Be 2 } }"
        $runner = Join-Path $PSScriptRoot '../Invoke-PesterSuite.ps1'
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $null = & $pwsh -NoProfile -NonInteractive -File $runner -Path $fixture 2>&1
        $LASTEXITCODE | Should Be 1
    }
    It 'returns success for an actually executed passing test' {
        $fixture = Join-Path $TestDrive 'passed.Tests.ps1'
        Set-Content -LiteralPath $fixture -Value "Describe 'fixture' { It 'passes' { 1 | Should Be 1 } }"
        $runner = Join-Path $PSScriptRoot '../Invoke-PesterSuite.ps1'
        $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $null = & $pwsh -NoProfile -NonInteractive -File $runner -Path $fixture 2>&1
        $LASTEXITCODE | Should Be 0
    }
}
