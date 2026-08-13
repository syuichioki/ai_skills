@echo off
setlocal

where.exe /Q pwsh.exe >nul 2>&1
if not errorlevel 1 goto :run_pwsh

set "windows_powershell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%windows_powershell%" goto :powershell_not_found

"%windows_powershell%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Manage-Skills.ps1" %*
exit /b %ERRORLEVEL%

:run_pwsh
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Manage-Skills.ps1" %*
exit /b %ERRORLEVEL%

:powershell_not_found
>&2 echo ERROR: PowerShell 7 ^(pwsh.exe^) and Windows PowerShell were not found.
exit /b 9009
