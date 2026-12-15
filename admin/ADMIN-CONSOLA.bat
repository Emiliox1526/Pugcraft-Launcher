@echo off
rem Version de consola del administrador (por si el panel no abre).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0admin.ps1" %*
pause
