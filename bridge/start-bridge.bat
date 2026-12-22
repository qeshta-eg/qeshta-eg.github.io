@echo off
setlocal
cd /d "%~dp0"
title Qeshta print bridge
echo.
echo  ===========================================================
echo   QESHTA PRINT BRIDGE
echo  ===========================================================
echo.
echo  [1/2] Closing any old bridge holding port 9111 ...
for /f "tokens=5" %%p in ('netstat -ano ^| findstr /c:":9111" ^| findstr /i "LISTENING"') do taskkill /f /pid %%p >nul 2>&1
timeout /t 2 /nobreak >nul
echo  [2/2] Starting bridge.ps1 from this folder ...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bridge.ps1"
echo.
echo  -----------------------------------------------------------
echo   The bridge has stopped. Read the message above.
echo   Press any key to close this window.
echo  -----------------------------------------------------------
pause >nul
endlocal
