@echo off
rem Portable launcher: no hard-coded Python or install path.
cd /d "%~dp0"
where pyw >nul 2>nul && (start "" pyw -3 "%~dp0xgui.pyw" & exit /b)
where pythonw >nul 2>nul && (start "" pythonw "%~dp0xgui.pyw" & exit /b)
start "" "%LOCALAPPDATA%\Programs\Python\Python312\pythonw.exe" "%~dp0xgui.pyw"
