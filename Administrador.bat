@echo off
rem Abre el panel de administrador. Con "consola" abre el menu de texto: Administrador.bat consola
if /i "%~1"=="consola" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0admin\admin.ps1"
  pause
  exit /b
)
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0admin\panel.ps1"
