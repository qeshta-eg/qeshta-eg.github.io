@echo off
chcp 65001 >nul
setlocal
set TASK=QeshtaBridge
set MARK=2026-12-29.1
set DIR=%~dp0
echo.
echo  Qeshta POS bridge - one time update
echo  ===================================
schtasks /End /TN "%TASK%" >nul 2>&1
timeout /t 2 /nobreak >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='%DIR%'; $f=Join-Path $d 'bridge.ps1'; $mark='%MARK%'; $ok=$false; if (Test-Path $f) { try { if ((Get-Content $f -Raw) -like ('*'+$mark+'*')) { $ok=$true } } catch {} }; if ($ok) { Write-Host '  local bridge.ps1 is already the new version' } else { $u='https://raw.githubusercontent.com/qeshta-eg/qeshta-eg.github.io/main/bridge/bridge.ps1'; $t=Join-Path $d 'bridge.new.ps1'; try { Invoke-WebRequest -UseBasicParsing -Uri ($u+'?t='+[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -OutFile $t -TimeoutSec 90; if ((Get-Item $t).Length -lt 40000) { throw 'downloaded file is too small' }; Copy-Item -Force $t $f; Remove-Item $t -Force -ErrorAction SilentlyContinue; Write-Host '  downloaded and replaced bridge.ps1' } catch { Write-Host ('  FAILED: ' + $_.Exception.Message); exit 1 } }; if (-not ((Get-Content $f -Raw) -like ('*'+$mark+'*'))) { Write-Host '  FAILED: bridge.ps1 is not the new version'; exit 1 }; Write-Host '  OK - bridge.ps1 is the new version'"
if errorlevel 1 goto fail
schtasks /Run /TN "%TASK%" >nul 2>&1
echo  Bridge restarted. Done - you can close this window.
goto end
:fail
echo  Nothing was changed. Send this screen to Zizo.
:end
echo.
pause
