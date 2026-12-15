@echo off
rem Servidor local de pruebas. Normalmente no hace falta: el panel lo enciende solo (Jugadores > Servidor).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0admin\serve.ps1"
pause
