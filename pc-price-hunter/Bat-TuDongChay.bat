@echo off
chcp 65001 >nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Cai-TuDongChay.ps1"
start "" "http://127.0.0.1:8787"
pause
