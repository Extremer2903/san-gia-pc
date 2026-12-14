@echo off
chcp 65001 >nul
title PC Price Hunter (http://127.0.0.1:8787)
echo Dang khoi dong PC Price Hunter tai http://127.0.0.1:8787 ...
echo Khong dong cua so nay neu muon tool tiep tuc tu quet va bao Telegram.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\server.ps1" -Port 8787 -OpenBrowser
pause
