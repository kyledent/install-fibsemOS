@echo off
rem Run fibsemOS from the Docker image with Docker Desktop. See fibsem-os-docker.ps1.
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0fibsem-os-docker.ps1" %*
set code=%ERRORLEVEL%
if "%~1"=="" pause
exit /b %code%
