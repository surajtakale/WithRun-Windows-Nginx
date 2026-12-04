@echo off
REM Backward compatibility — same localhost proxy as Install.bat
call "%~dp0Install.bat"
exit /b %ERRORLEVEL%