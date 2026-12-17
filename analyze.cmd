@echo off
rem displaywatch - analyze the log
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0analyze-log.ps1" %*
pause
