@echo off
setlocal
chcp 65001 >nul

echo [案内] 起動中の Antigravity / Cursor / Codex は開始前に終了確認を行います。
echo.

where.exe /Q pwsh.exe >nul 2>&1
if not errorlevel 1 goto :run_pwsh

set "windows_powershell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%windows_powershell%" goto :powershell_not_found

"%windows_powershell%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Update-AiEnvironment.ps1" %*
set "exit_code=%ERRORLEVEL%"
goto :finish

:run_pwsh
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Update-AiEnvironment.ps1" %*
set "exit_code=%ERRORLEVEL%"
goto :finish

:powershell_not_found
>&2 echo ERROR: PowerShell 7 ^(pwsh.exe^) and Windows PowerShell were not found.
set "exit_code=9009"

:finish
if "%~1"=="" (
  echo.
  pause
)
exit /b %exit_code%
