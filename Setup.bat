@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0tools\setup_windows.ps1"
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" echo Setup failed. Review the error above and run Setup.bat again.
pause
exit /b %rc%
