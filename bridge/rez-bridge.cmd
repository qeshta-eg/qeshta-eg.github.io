@echo off
chcp 65001 >nul
cd /d "%~dp0"
title Qeshta bridge - rez
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rez-bridge.ps1" %*
pause
