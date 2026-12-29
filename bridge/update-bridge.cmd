@echo off
chcp 65001 >nul
setlocal
set TASK=QeshtaBridge
set DIR=%~dp0
echo.
echo  Qeshta POS bridge - one time update
echo  -----------------------------------
echo  Updating bridge.ps1 from the server...
schtasks /End /TN "%TASK%" >nul 2>&1
timeout /t 2 /nobreak >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='%DIR%'; $u='https://raw.githubusercontent.com/qeshta-eg/qeshta-eg.github.io/main/bridge/bridge.ps1'; $t=Join-Path $d 'bridge.new.ps1'; try { Invoke-WebRequest -UseBasicParsing -Uri ($u+'?t='+[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -OutFile $t -TimeoutSec 90; if ((Get-Item $t).Length -lt 40000) { throw 'downloaded file is too small' }; Copy-Item -Force $t (Join-Path $d 'bridge.ps1'); Remove-Item $t -Force -ErrorAction SilentlyContinue; Write-Host '  OK - bridge.ps1 updated' } catch { Write-Host ('  FAILED: ' + $_.Exception.Message); exit 1 }"
if errorlevel 1 goto end
schtasks /Run /TN "%TASK%" >nul 2>&1
echo  Bridge restarted. You can close this window.
:end
echo.
pause
