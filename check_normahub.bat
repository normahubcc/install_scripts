@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0doctor.ps1" %*
set "CODE=%ERRORLEVEL%"
exit /b %CODE%
