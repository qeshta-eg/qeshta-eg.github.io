@echo off
setlocal
chcp 65001 >nul
title Qeshta POS - printer queue
echo.
echo === Printers installed on this PC ===
powershell -NoProfile -ExecutionPolicy Bypass -Command "$e='XP-80';$a=@(Get-Printer | ForEach-Object { $_.Name });$a | ForEach-Object { Write-Host ('  - ' + $_) };Write-Host '';if($a -contains $e){Write-Host ('RESULT: OK - queue ' + $e + ' exists')}else{$c=@($a | Where-Object { $_ -match '^XP-80\s*\(copy' });if($c.Count -gt 0){$s=$c[0];try{Rename-Printer -Name $s -NewName $e -ErrorAction Stop;Write-Host ('RESULT: renamed ' + $s + ' to ' + $e)}catch{Write-Host ('RESULT: rename failed - ' + $_.Exception.Message)}}else{Write-Host ('RESULT: no queue named ' + $e + ' - install the printer and name it XP-80')}}"
echo.
pause
