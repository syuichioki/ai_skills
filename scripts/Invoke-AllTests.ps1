[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$failures = [Collections.Generic.List[string]]::new()
$pesterRunner = Join-Path $PSScriptRoot 'Invoke-PesterSuite.ps1'

function Invoke-TestSuite {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Command
    )
    Write-Host "`n=== $Name ===" -ForegroundColor Cyan
    try {
        $global:LASTEXITCODE = 0
        & $Command
        if ($LASTEXITCODE -ne 0) { throw "Exit code $LASTEXITCODE" }
        Write-Host "PASSED: $Name" -ForegroundColor Green
    }
    catch {
        Write-Host "FAILED: $Name ($($_.Exception.Message))" -ForegroundColor Red
        $failures.Add($Name)
    }
}

# Required suites fail explicitly when the prerequisite is unavailable.
Invoke-TestSuite -Name 'Pester (pwsh): scripts/Tests' -Command {
    $pwsh = Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1
    & $pwsh.Source -NoProfile -NonInteractive -File $pesterRunner -Path (Join-Path $PSScriptRoot 'Tests')
}

foreach ($file in @('SkillManager.Tests.ps1', 'SkillCatalog.Tests.ps1')) {
    Invoke-TestSuite -Name "Pester (PS 5.1): $file" -Command {
        if (-not $env:SystemRoot) { throw 'Windows PowerShell 5.1 is required.' }
        $winPs = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
        if (-not (Test-Path -LiteralPath $winPs -PathType Leaf)) { throw 'Windows PowerShell 5.1 not found.' }
        & $winPs -NoProfile -NonInteractive -File $pesterRunner -Path (Join-Path $PSScriptRoot "Tests/$file")
    }
}

Invoke-TestSuite -Name 'dotnet test: AiRunner.sln' -Command {
    $dotnet = Get-Command dotnet -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $results = Join-Path ([IO.Path]::GetTempPath()) ('ai-skills-tests-' + [guid]::NewGuid().ToString('N'))
    try {
        [void][IO.Directory]::CreateDirectory($results)
        & $dotnet.Source test (Join-Path $repositoryRoot 'tools/AiRunner/AiRunner.sln') --verbosity minimal --logger trx --results-directory $results
        if ($LASTEXITCODE -ne 0) { throw "dotnet test exited $LASTEXITCODE" }
        $trxFiles = @(Get-ChildItem -LiteralPath $results -Filter '*.trx' -Recurse -File)
        if ($trxFiles.Count -eq 0) { throw 'No .NET test results were produced.' }
        foreach ($trx in $trxFiles) {
            [xml]$report = Get-Content -LiteralPath $trx.FullName -Raw
            $counters = $report.SelectSingleNode('//*[local-name()="Counters"]')
            if ($null -eq $counters -or [int]$counters.GetAttribute('executed') -le 0 -or
                [int]$counters.GetAttribute('passed') -le 0 -or [int]$counters.GetAttribute('failed') -gt 0) {
                throw 'A .NET test result is empty or failed.'
            }
            Write-Host "Test results: $($counters.GetAttribute('passed')) passed / $($counters.GetAttribute('total')) total"
        }
    }
    finally {
        if (Test-Path -LiteralPath $results) { Remove-Item -LiteralPath $results -Recurse -Force }
    }
}

Invoke-TestSuite -Name 'node --test: BrowserReader' -Command {
    $node = Get-Command node -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $testFiles = @(Get-ChildItem -LiteralPath (Join-Path $repositoryRoot 'tools/BrowserReader/tests') -Filter '*.test.mjs' -File | ForEach-Object { $_.FullName })
    if ($testFiles.Count -eq 0) { throw 'No BrowserReader test files found.' }
    $output = @(& $node.Source --test --test-reporter=tap @testFiles)
    $exitCode = $LASTEXITCODE
    $output | Write-Host
    if ($exitCode -ne 0 -or -not ($output -match '^# pass [1-9][0-9]*\s*$')) {
        throw 'Node test failed or no passing tests were reported.'
    }
}

Write-Host "`n=== Test Summary ===" -ForegroundColor Cyan
if ($failures.Count -gt 0) {
    Write-Host ("Failed or unavailable suites: {0}" -f ($failures -join ', ')) -ForegroundColor Red
    exit 1
}
Write-Host 'All required test suites passed.' -ForegroundColor Green
exit 0
