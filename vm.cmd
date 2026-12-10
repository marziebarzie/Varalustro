@echo off
rem Windows entry point for vm.ps1; works from cmd.exe and PowerShell without
rem changing the PowerShell execution policy.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm.ps1" %*
exit /b %ERRORLEVEL%
