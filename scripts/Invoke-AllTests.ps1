[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$failures = [Collections.Generic.List[string]]::new()

function Invoke-TestSuite {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Command
    )

    Write-Host "`n=== $Name ===" -ForegroundColor Cyan
    & $Command
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAILED: $Name (exit $LASTEXITCODE)" -ForegroundColor Red
        $failures.Add($Name)
    }
    else {
        Write-Host "PASSED: $Name" -ForegroundColor Green
    }
}

# 1. PowerShell 7 (pwsh) Pester
if (Get-Command pwsh -ErrorAction SilentlyContinue) {
    Invoke-TestSuite -Name 'Pester (pwsh): scripts\Tests' -Command {
        & pwsh -NoProfile -Command "& { `$r = Invoke-Pester -Path '$repositoryRoot\scripts\Tests' -PassThru; if (`$r.FailedCount -gt 0) { exit 1 } }"
    }
    Invoke-TestSuite -Name 'Pester (pwsh): delegate-to-cursor\tests' -Command {
        & pwsh -NoProfile -Command "& { `$r = Invoke-Pester -Path '$repositoryRoot\.codex\skills\delegate-to-cursor\tests' -PassThru; if (`$r.FailedCount -gt 0) { exit 1 } }"
    }
}
else {
    Write-Host 'SKIPPED: pwsh not found' -ForegroundColor Yellow
}

# 2. Windows PowerShell 5.1 compatibility tests
$winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (Test-Path -LiteralPath $winPs -PathType Leaf) {
    Invoke-TestSuite -Name 'Pester (PS 5.1): SkillManager & SkillCatalog' -Command {
        & $winPs -NoProfile -NonInteractive -Command "& { `$r1 = Invoke-Pester -Path '$repositoryRoot\.codex\skills\delegate-to-cursor\tests\SkillManager.Tests.ps1' -PassThru; `$r2 = Invoke-Pester -Path '$repositoryRoot\scripts\Tests\SkillCatalog.Tests.ps1' -PassThru; if (`$r1.FailedCount -gt 0 -or `$r2.FailedCount -gt 0) { exit 1 } }"
    }
}

# 3. .NET tests (AiRunner)
if (Get-Command dotnet -ErrorAction SilentlyContinue) {
    Invoke-TestSuite -Name 'dotnet test: AiRunner.sln' -Command {
        & dotnet test (Join-Path $repositoryRoot 'tools\AiRunner\AiRunner.sln') --verbosity minimal
    }
}

# 4. Node tests (BrowserReader)
if (Get-Command node -ErrorAction SilentlyContinue) {
    Invoke-TestSuite -Name 'node --test: BrowserReader' -Command {
        $testFiles = @(Get-ChildItem -LiteralPath (Join-Path $repositoryRoot 'tools\BrowserReader\tests') -Filter '*.test.mjs' | ForEach-Object { $_.FullName })
        & node --test @testFiles
    }
}

Write-Host "`n=== Test Summary ===" -ForegroundColor Cyan
if ($failures.Count -gt 0) {
    Write-Host ("Failed suites: {0}" -f ($failures -join ', ')) -ForegroundColor Red
    exit 1
}
Write-Host 'All test suites passed.' -ForegroundColor Green
exit 0
