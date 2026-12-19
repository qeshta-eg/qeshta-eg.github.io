$ErrorActionPreference = "Continue"
$Dir = Join-Path $env:LOCALAPPDATA "QeshtaBridge"
$ps1 = Join-Path $Dir "bridge.ps1"
$cfg = Join-Path $Dir "bridge.config.json"
$Log = Join-Path $Dir "bridge.log"
$Launch = Join-Path $Dir "bridge.launch.log"

Write-Host ""
Write-Host "  Qeshta print bridge - setup"
Write-Host "  --------------------------"
Write-Host ("  Folder: " + $Dir)
Write-Host ""

if (-not (Test-Path $ps1)) { Write-Host ("  FAILED: bridge.ps1 missing in " + $Dir); exit 1 }
if (-not (Test-Path $cfg)) { Write-Host ("  FAILED: bridge.config.json missing in " + $Dir); exit 1 }

Write-Host "  [1/4] Stopping old copies..."
try {
  Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and ($_.CommandLine -like '*QeshtaBridge.vbs*' -or $_.CommandLine -like '*-File*bridge.ps1*') } | ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {} }
} catch { Write-Host ("        could not list processes: " + $_.Exception.Message) }
Start-Sleep -Seconds 2

Write-Host "  [2/4] Registering auto start (scheduled task)..."
$taskOk = $false
try {
  $act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps1 + '"')
  $trg = New-ScheduledTaskTrigger -AtLogOn
  $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
  $prn = New-ScheduledTaskPrincipal -UserId ([string]$env:USERNAME) -LogonType Interactive -RunLevel Limited
  Register-ScheduledTask -TaskName "QeshtaBridge" -Action $act -Trigger $trg -Settings $set -Principal $prn -Force -ErrorAction Stop | Out-Null
  $taskOk = $true
  Write-Host "        scheduled task 'QeshtaBridge' created"
} catch {
  Write-Host ("        scheduled task failed: " + $_.Exception.Message)
}

$vbs = ""
if (-not $taskOk) {
  Write-Host "        falling back to Startup folder launcher"
  try {
    $startup = [Environment]::GetFolderPath('Startup')
    $vbs = Join-Path $startup "QeshtaBridge.vbs"
    $lines = @(
      'On Error Resume Next',
      'Set sh = CreateObject("WScript.Shell")',
      'Set fso = CreateObject("Scripting.FileSystemObject")',
      ('logf = "' + $Launch + '"'),
      'Do',
      ('  rc = sh.Run("powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $ps1 + '""", 0, True)'),
      '  Set f = fso.OpenTextFile(logf, 8, True)',
      '  f.WriteLine Now & " exit code=" & rc & " err=" & Err.Number & " " & Err.Description',
      '  f.Close',
      '  WScript.Sleep 5000',
      'Loop'
    )
    Set-Content -Path $vbs -Value $lines -Encoding ASCII
    Write-Host ("        wrote " + $vbs)
  } catch {
    Write-Host ("        startup launcher failed: " + $_.Exception.Message)
  }
}

Write-Host "  [3/4] Starting it now..."
if ($taskOk) {
  try { Start-ScheduledTask -TaskName "QeshtaBridge" -ErrorAction Stop; Write-Host "        task started" }
  catch { Write-Host ("        task start failed: " + $_.Exception.Message) }
} elseif ($vbs -ne "") {
  try { Start-Process -FilePath "wscript.exe" -ArgumentList ('"' + $vbs + '"') -WindowStyle Hidden; Write-Host "        launcher started" }
  catch { Write-Host ("        launcher start failed: " + $_.Exception.Message) }
}

Start-Sleep -Seconds 9

Write-Host "  [4/4] Checking port 9111..."
$ok = $false
try {
  $r = Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:9111/ping" -TimeoutSec 6
  Write-Host ("        PASS - " + $r.Content)
  $ok = $true
} catch {
  Write-Host ("        FAIL - " + $_.Exception.Message)
}

Write-Host ""
$taskExists = $false
try { $taskExists = [bool](Get-ScheduledTask -TaskName "QeshtaBridge" -ErrorAction Stop) } catch { $taskExists = $false }
Write-Host ("  scheduled task exists: " + $taskExists)
if ($taskExists) {
  try {
    $info = Get-ScheduledTaskInfo -TaskName "QeshtaBridge" -ErrorAction Stop
    Write-Host ("  last task result: " + $info.LastTaskResult + "  (267009 = still running, that is good)")
  } catch { Write-Host "  last task result: unknown" }
}

Write-Host ""
Write-Host "  ---- bridge.log (last 12 lines) ----"
if (Test-Path $Log) { Get-Content $Log -Tail 12 } else { Write-Host "  (no bridge.log yet)" }
if (Test-Path $Launch) {
  Write-Host ""
  Write-Host "  ---- bridge.launch.log ----"
  Get-Content $Launch -Tail 8
}

if (-not $ok) {
  Write-Host ""
  Write-Host "  RESULT: FAIL - opening a visible bridge window so printing keeps working."
  try { Start-Process -FilePath "powershell.exe" -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $ps1 + '"') } catch {}
  Start-Sleep -Seconds 7
  try {
    $r2 = Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:9111/ping" -TimeoutSec 6
    Write-Host ("  fallback window: PASS - " + $r2.Content)
    Write-Host "  Keep that window open. Send me the text above."
  } catch {
    Write-Host ("  fallback window: FAIL - " + $_.Exception.Message)
  }
} else {
  Write-Host ""
  Write-Host "  RESULT: PASS - the bridge runs hidden and starts with Windows."
}
