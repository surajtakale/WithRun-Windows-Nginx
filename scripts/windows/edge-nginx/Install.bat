@echo off
title WithRun edge nginx - localhost proxy
cd /d "%~dp0"
if not exist "%~dp0logs" mkdir "%~dp0logs" 2>nul

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installer\invoke-elevated-setup.ps1"
set ERR=%errorlevel%
if %ERR% neq 0 (
  echo.
  echo Setup failed. Exit code: %ERR%
  echo.
  echo Log folders:
  echo   %~dp0logs\
  echo   %TEMP%\withrun-edge-nginx\
  echo.
  if exist "%TEMP%\withrun-edge-nginx\latest.log" (
    echo --- Last 40 lines of fallback log ---
    powershell -NoProfile -Command "Get-Content -LiteralPath ($env:TEMP + '\withrun-edge-nginx\latest.log') -Tail 40 -ErrorAction SilentlyContinue"
    echo --- end log ---
  ) else (
    echo Run Install.bat again and read the elevated window.
  )
  echo.
  pause
)
exit /b %ERR%