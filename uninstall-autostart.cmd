@echo off
rem displaywatch - remove logon autostart
setlocal
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v DisplayWatch /f
if errorlevel 1 (
  echo [INFO] key not present, nothing to remove
) else (
  echo [OK] autostart removed
)
echo.
pause
