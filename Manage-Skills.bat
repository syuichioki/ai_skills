@echo off
setlocal

pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Manage-Skills.ps1" %*
exit /b %ERRORLEVEL%
