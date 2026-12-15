@echo off
rem Abre el panel de administrador de Spiced Cider.
cd /d "%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0panel\panel.ps1"
