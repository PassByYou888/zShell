@echo off
rem Thin wrapper around build.ps1 so the demos can be built from cmd.exe.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
exit /b %ERRORLEVEL%