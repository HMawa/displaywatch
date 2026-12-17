@echo off
rem displaywatch - foreground test run (60 seconds), then exit
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0displaywatch.ps1" -DurationSec 60 %*
echo.
echo --- test run finished, log file: %~dp0displaywatch.log ---
pause
