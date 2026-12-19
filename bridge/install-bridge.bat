@echo off
setlocal
title Qeshta print bridge - setup
set "DIR=%~dp0"
echo.
echo   Qeshta print bridge - setup
echo   --------------------------
echo.
echo   [1/5] Downloading the latest bridge...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.ps1' -OutFile ('%DIR%bridge.ps1') -ErrorAction Stop } catch { exit 1 }"
if errorlevel 1 ( echo   FAILED: could not download bridge.ps1 - check the internet and run this again. & pause & exit /b 1 )
if not exist "%DIR%bridge.config.json" powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -UseBasicParsing 'https://qeshta-eg.github.io/bridge/bridge.config.json' -OutFile ('%DIR%bridge.config.json') -ErrorAction Stop } catch { exit 1 }"
if not exist "%DIR%bridge.config.json" ( echo   FAILED: bridge.config.json is missing and could not be downloaded. & pause & exit /b 1 )
echo   [2/5] Stopping old copies...
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and ($_.CommandLine -like '*QeshtaBridge.vbs*' -or $_.CommandLine -like '*-File*bridge.ps1*') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
timeout /t 2 >nul
echo   [3/5] Installing auto start...
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "VBS=%STARTUP%\QeshtaBridge.vbs"
> "%VBS%" echo On Error Resume Next
>> "%VBS%" echo Set sh = CreateObject("WScript.Shell")
>> "%VBS%" echo Set fso = CreateObject("Scripting.FileSystemObject")
>> "%VBS%" echo logf = "%DIR%bridge.launch.log"
>> "%VBS%" echo Do
>> "%VBS%" echo   rc = sh.Run("powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%DIR%bridge.ps1""", 0, True)
>> "%VBS%" echo   Set f = fso.OpenTextFile(logf, 8, True)
>> "%VBS%" echo   f.WriteLine Now ^& " bridge exited code=" ^& rc ^& " err=" ^& Err.Number ^& " " ^& Err.Description
>> "%VBS%" echo   f.Close
>> "%VBS%" echo   WScript.Sleep 5000
>> "%VBS%" echo Loop
echo   [4/5] Starting it now, detached from this window...
explorer.exe "%VBS%"
timeout /t 9 >nul
echo   [5/5] Checking that it answers on port 9111...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $r = Invoke-WebRequest -UseBasicParsing 'http://127.0.0.1:9111/ping' -TimeoutSec 6; Write-Host ('   PASS - bridge answered: ' + $r.Content) } catch { Write-Host ('   FAIL - no answer: ' + $_.Exception.Message); exit 1 }"
set "RC=%errorlevel%"
echo.
echo   ---- bridge.log (last 12 lines) ----
powershell -NoProfile -Command "if (Test-Path '%DIR%bridge.log') { Get-Content '%DIR%bridge.log' -Tail 12 } else { '   (no bridge.log)' }"
echo.
echo   ---- bridge.launch.log ----
powershell -NoProfile -Command "if (Test-Path '%DIR%bridge.launch.log') { Get-Content '%DIR%bridge.launch.log' -Tail 8 } else { '   (no launch log - the starter never ran)' }"
echo.
if "%RC%"=="1" ( echo   RESULT: FAIL - the bridge is not running. Send the text above. ) else ( echo   RESULT: PASS - the bridge is running hidden and will start with Windows. )
echo.
pause
