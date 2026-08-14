@echo off
rem compat forward to scripts\dsh-send.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\dsh-send.ps1" %*
