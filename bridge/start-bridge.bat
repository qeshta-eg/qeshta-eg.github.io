@echo off
setlocal
cd /d "%~dp0"
title Qeshta print bridge
echo.
echo  ===========================================================
echo   QESHTA PRINT BRIDGE
echo  ===========================================================
echo.
echo  [1/3] Closing any old bridge holding port 9111 ...
for /f "tokens=5" %%p in ('netstat -ano ^| findstr /c:":9111" ^| findstr /i "LISTENING"') do taskkill /f /pid %%p >nul 2>&1
timeout /t 2 /nobreak >nul
echo  [2/3] Downloading the current bridge.ps1 ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try{Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/qeshta-eg/qeshta-eg.github.io/main/bridge/bridge.ps1' -OutFile (Join-Path '%~dp0' 'bridge.ps1') -TimeoutSec 30}catch{exit 1}"
if errorlevel 1 (
  echo  FAILED to download bridge.ps1 - check the internet connection.
  echo  Press any key to close.
  pause >nul
  exit /b 1
)
echo  [3/3] Starting bridge ...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bridge.ps1"
echo.
echo  -----------------------------------------------------------
echo   The bridge has stopped. Read the message above.
echo   Press any key to close this window.
echo  -----------------------------------------------------------
pause >nul
endlocal
