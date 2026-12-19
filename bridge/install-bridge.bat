@echo off
setlocal
title Qeshta print bridge - one time setup
set "DIR=%~dp0"
echo.
echo   Qeshta print bridge - one time setup
echo   -----------------------------------
echo.
echo   [1/4] Downloading the latest bridge files...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.ps1' -OutFile ('%DIR%bridge.ps1') -ErrorAction Stop } catch { exit 1 }"
if errorlevel 1 ( echo. & echo   FAILED: could not download bridge.ps1. Check the internet and run this file again. & echo. & pause & exit /b 1 )
if not exist "%DIR%bridge.config.json" powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.config.json' -OutFile ('%DIR%bridge.config.json') -ErrorAction Stop } catch { exit 1 }"
if not exist "%DIR%bridge.config.json" ( echo. & echo   FAILED: bridge.config.json is missing and could not be downloaded. & echo. & pause & exit /b 1 )
echo   [2/4] Stopping any old copy...
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and ($_.CommandLine -like '*QeshtaBridge.vbs*' -or $_.CommandLine -like '*-File*bridge.ps1*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
timeout /t 2 >nul
echo   [3/4] Installing auto start (no window, restarts itself)...
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "VBS=%STARTUP%\QeshtaBridge.vbs"
> "%VBS%" echo Set sh = CreateObject("WScript.Shell")
>> "%VBS%" echo Do
>> "%VBS%" echo   sh.Run "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%DIR%bridge.ps1""", 0, True
>> "%VBS%" echo   WScript.Sleep 5000
>> "%VBS%" echo Loop
echo   [4/4] Starting it now...
wscript.exe "%VBS%"
timeout /t 5 >nul
start "" http://127.0.0.1:9111/ping
echo.
echo   DONE.
echo   - The bridge now starts by itself every time Windows starts.
echo   - No window opens. If it ever stops, it starts again within 5 seconds.
echo   - The PC is kept awake while it runs, so it does not fall asleep.
echo   - Log file for support: %DIR%bridge.log
echo.
echo   The page that just opened should say: "ok":true
echo   Keep this folder where it is. If you move it, run this file again.
echo.
pause
