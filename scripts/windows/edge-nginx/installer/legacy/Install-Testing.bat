@echo off
REM Backward compatibility — use Install.bat in the package root.
call "%~dp0..\..\Install.bat"
exit /b %ERRORLEVEL%