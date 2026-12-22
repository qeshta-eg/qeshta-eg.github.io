@echo off
setlocal
cd /d "%~dp0"
title Qeshta print bridge
echo.
echo  ===========================================================
echo   QESHTA PRINT BRIDGE
echo  ===========================================================
echo.
echo  [1/4] Closing any old bridge holding port 9111 ...
for /f "tokens=5" %%p in ('netstat -ano ^| findstr /c:":9111" ^| findstr /i "LISTENING"') do taskkill /f /pid %%p >nul 2>&1
timeout /t 2 /nobreak >nul
set "NEW=%~dp0bridge.new.ps1"
if exist "%NEW%" del /f /q "%NEW%"
echo  [2/4] Downloading the current bridge.ps1 ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12;try{Invoke-WebRequest -UseBasicParsing -Headers @{Accept='application/vnd.github.raw'} -Uri 'https://api.github.com/repos/qeshta-eg/qeshta-eg.github.io/contents/bridge/bridge.ps1?ref=main' -OutFile '%~dp0bridge.new.ps1' -TimeoutSec 45}catch{exit 1}"
if errorlevel 1 powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12;try{Invoke-WebRequest -UseBasicParsing -Uri 'https://qeshta-eg.github.io/bridge/bridge.ps1' -OutFile '%~dp0bridge.new.ps1' -TimeoutSec 45}catch{exit 1}"
if not exist "%NEW%" goto bad
echo  [3/4] Checking the file ...
findstr /c:"[System.UInt32]2147483649" "%NEW%" >nul
if errorlevel 1 goto bad
move /y "%NEW%" "%~dp0bridge.ps1" >nul
echo  [4/4] Starting bridge ...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bridge.ps1"
echo.
echo  -----------------------------------------------------------
echo   The bridge has stopped. Read the message above.
echo   Press any key to close this window.
echo  -----------------------------------------------------------
pause >nul
endlocal
exit /b 0
:bad
echo.
echo  FAILED: could not get a good bridge.ps1.
echo  Check the internet and run this file again.
echo  Press any key to close.
pause >nul
endlocal
exit /b 1
