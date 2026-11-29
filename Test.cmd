@echo off
setlocal DisableDelayedExpansion
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -Sta -File "%~dp0Test.ps1"
set "rc=%errorlevel%"
echo.
echo Test exit code: %rc%
pause
exit /b %rc%
