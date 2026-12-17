@echo off
rem displaywatch - install logon autostart (HKCU Run, no admin needed)
setlocal
set "RC=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%~dp0displaywatch.ps1\""
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v DisplayWatch /t REG_SZ /d "%RC%" /f
if errorlevel 1 (
  echo [FAILED] could not write HKCU Run key
) else (
  echo [OK] autostart installed. Current value:
  reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v DisplayWatch
)
echo.
pause
