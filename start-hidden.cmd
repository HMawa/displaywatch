@echo off
rem displaywatch - start recorder hidden (minimized window)
setlocal
start "displaywatch" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0displaywatch.ps1" %*
exit /b 0
