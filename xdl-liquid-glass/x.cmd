@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0x.ps1" %*
exit /b %ERRORLEVEL%
