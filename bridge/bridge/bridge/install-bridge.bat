@echo off
setlocal
title Qeshta print bridge - one time setup
set "DIR=%~dp0"
if not exist "%DIR%bridge.ps1" ( echo. & echo   bridge.ps1 was not found next to this file. Put install-bridge.bat in the same folder as bridge.ps1 and run it again. & echo. & pause & exit /b 1 )
if not exist "%DIR%bridge.config.json" ( echo. & echo   bridge.config.json was not found next to this file. & echo. & pause & exit /b 1 )
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "VBS=%STARTUP%\QeshtaBridge.vbs"
> "%VBS%" echo Set s = CreateObject("WScript.Shell")
>> "%VBS%" echo s.Run "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%DIR%bridge.ps1""", 0, False
echo.
echo   Done. The bridge now starts by itself, with no window, every time Windows starts.
echo   To check it is running, open this in Chrome:  http://127.0.0.1:9111/ping
echo.
echo   Starting it now...
wscript.exe "%VBS%"
timeout /t 4 >nul
start "" http://127.0.0.1:9111/ping
echo.
echo   Keep this folder where it is. If you ever move it, run install-bridge.bat again.
echo.
pause
