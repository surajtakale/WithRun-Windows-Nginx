@echo off
title WithRun edge nginx - Production
cd /d "%~dp0"
if not exist "%~dp0logs" mkdir "%~dp0logs" 2>nul

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0invoke-elevated-setup.ps1" -Environment Production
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
    echo No fallback log found at %%TEMP%%\withrun-edge-nginx\latest.log
    echo If the admin window closed too fast, run Install-Production.bat again and read the red text in the elevated window.
  )
  echo.
  pause
)
exit /b %ERR%