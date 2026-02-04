@echo off
REM Batch file that launches the PowerShell toolkit with administrator privileges.

REM Store the directory where this script is located
set SCRIPT_DIR=%~dp0

REM Start PowerShell elevated and run main.ps1 from this directory
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "Start-Process PowerShell -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%SCRIPT_DIR%main.ps1""' -Verb RunAs"
