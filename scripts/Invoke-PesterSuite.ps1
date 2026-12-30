# Compatible with Windows PowerShell 5.1 and PowerShell 7.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Path)

$ErrorActionPreference = 'Stop'
try {
    if (-not (Test-Path -LiteralPath $Path)) { throw 'Test path not found.' }
    Import-Module Pester -RequiredVersion 4.10.1 -ErrorAction Stop
    $result = Invoke-Pester -Path $Path -PassThru
    if ($null -eq $result -or $result.TotalCount -le 0 -or
        $result.PassedCount -le 0 -or $result.FailedCount -gt 0 -or
        # Pester 5 can report failure for discovery/setup/teardown outside test cases.
        ($result.PSObject.Properties['Result'] -and $result.Result -ne 'Passed')) {
        throw 'Pester did not execute passing tests or reported a failure.'
    }
    Write-Host ("Pester results: total={0} passed={1} failed={2} skipped={3}" -f $result.TotalCount, $result.PassedCount, $result.FailedCount, $result.SkippedCount)
    exit 0
}
catch {
    Write-Error -ErrorAction Continue $_
    exit 1
}
