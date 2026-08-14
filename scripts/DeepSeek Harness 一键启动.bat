@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0dsh-launch.ps1"
if errorlevel 1 (
    echo.
    pause
)
