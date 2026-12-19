@echo off
title Qeshta print bridge
cd /d "%~dp0"
echo.
echo Bridge running on 9111 - keep this window open
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bridge.ps1"
echo.
echo Bridge stopped. Close this window or press a key to try again.
pause
