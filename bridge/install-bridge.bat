@echo off
setlocal
title Qeshta print bridge - setup
set "TARGET=%LOCALAPPDATA%\QeshtaBridge"
echo.
echo   Qeshta print bridge - setup
echo   --------------------------
echo   Installing to: %TARGET%
echo.
if not exist "%TARGET%" mkdir "%TARGET%"
echo   [1/3] Downloading bridge.ps1 ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.ps1' -OutFile ('%TARGET%\bridge.ps1') -ErrorAction Stop } catch { Write-Host ('   download failed: ' + $_.Exception.Message); exit 1 }"
if errorlevel 1 ( echo   FAILED - check the internet and run this file again. & pause & exit /b 1 )
echo   [2/3] Downloading bridge.config.json ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.config.json' -OutFile ('%TARGET%\bridge.config.json') -ErrorAction Stop } catch { Write-Host ('   download failed: ' + $_.Exception.Message); exit 1 }"
if errorlevel 1 ( echo   FAILED - check the internet and run this file again. & pause & exit /b 1 )
echo   [3/3] Downloading the setup script ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/install-bridge.ps1' -OutFile ('%TARGET%\install-bridge.ps1') -ErrorAction Stop } catch { Write-Host ('   download failed: ' + $_.Exception.Message); exit 1 }"
if errorlevel 1 ( echo   FAILED - check the internet and run this file again. & pause & exit /b 1 )
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%TARGET%\install-bridge.ps1"
echo.
pause
