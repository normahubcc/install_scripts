@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Tool opencode %*
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" echo Installation failed. 1>&2
exit /b %CODE%
