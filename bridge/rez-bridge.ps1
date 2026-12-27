# Qeshta POS - print bridge (PowerShell only, no Node needed)
# Listens on http://127.0.0.1:9111/ and prints receipts two ways:
#   1) Windows print queue (USB): raw ESC/POS through winspool WritePrinter
#   2) Network printer: raw ESC/POS over TCP port 9100
# Logs every request to bridge.log next to this script.

param(
  [int]$Port = 9111,
  [string]$Queue = "XP-80",
  [string]$TcpIp = "192.168.1.151",
  [int]$TcpPort = 9100,
  [switch]$SelfTest
)

$ErrorActionPreference = "Stop"
$LogFile = Join-Path $PSScriptRoot "bridge.log"
try {
  if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 2000000)) {
    $old = Join-Path $PSScriptRoot "bridge.old.log"
    if (Test-Path $old) { Remove-Item $old -Force -ErrorAction SilentlyContinue }
    Move-Item $LogFile $old -Force -ErrorAction SilentlyContinue
  }
} catch {}
$MaxBody = 4 * 1024 * 1024

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.ComponentModel;
public class QeshtaRaw {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public class DOCINFOA { public string pDocName; public string pOutputFile; public string pDataType; }
  [DllImport("winspool.Drv", EntryPoint="OpenPrinterW", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool OpenPrinter(string src, out IntPtr hPrinter, IntPtr pd);
  [DllImport("winspool.Drv", EntryPoint="ClosePrinter", SetLastError=true)]
  public static extern bool ClosePrinter(IntPtr hPrinter);
  [DllImport("winspool.Drv", EntryPoint="StartDocPrinterW", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool StartDocPrinter(IntPtr hPrinter, int level, [In, MarshalAs(UnmanagedType.LPStruct)] DOCINFOA di);
  [DllImport("winspool.Drv", EntryPoint="EndDocPrinter", SetLastError=true)]
  public static extern bool EndDocPrinter(IntPtr hPrinter);
  [DllImport("winspool.Drv", EntryPoint="StartPagePrinter", SetLastError=true)]
  public static extern bool StartPagePrinter(IntPtr hPrinter);
  [DllImport("winspool.Drv", EntryPoint="EndPagePrinter", SetLastError=true)]
  public static extern bool EndPagePrinter(IntPtr hPrinter);
  [DllImport("winspool.Drv", EntryPoint="WritePrinter", SetLastError=true)]
  public static extern bool WritePrinter(IntPtr hPrinter, IntPtr pBytes, int dwCount, out int dwWritten);
  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint SetThreadExecutionState(uint esFlags);

  static string Err(int code) {
    try { return code + " " + new Win32Exception(code).Message; } catch { return code.ToString(); }
  }
  public static string Send(string printer, byte[] bytes) {
    IntPtr h;
    if (!OpenPrinter(printer, out h, IntPtr.Zero)) return "OpenPrinter failed: " + Err(Marshal.GetLastWin32Error());
    string result = "";
    DOCINFOA di = new DOCINFOA();
    di.pDocName = "Qeshta Receipt";
    di.pDataType = "RAW";
    if (!StartDocPrinter(h, 1, di)) {
      result = "StartDocPrinter failed: " + Err(Marshal.GetLastWin32Error());
    } else {
      if (!StartPagePrinter(h)) result = "StartPagePrinter failed: " + Err(Marshal.GetLastWin32Error());
      else {
        IntPtr p = Marshal.AllocCoTaskMem(bytes.Length);
        Marshal.Copy(bytes, 0, p, bytes.Length);
        int written;
        bool ok = WritePrinter(h, p, bytes.Length, out written);
        int code = Marshal.GetLastWin32Error();
        Marshal.FreeCoTaskMem(p);
        EndPagePrinter(h);
        if (!ok) result = "WritePrinter failed: " + Err(code) + " (written " + written + " of " + bytes.Length + ")";
        else if (written < bytes.Length) result = "WritePrinter partial: " + written + " of " + bytes.Length;
      }
      EndDocPrinter(h);
    }
    ClosePrinter(h);
    return result;
  }
  public static byte[] EscPosFromBitmap(System.Drawing.Bitmap bmp) {
    int w = bmp.Width; int h = bmp.Height;
    System.Drawing.Rectangle rect = new System.Drawing.Rectangle(0, 0, w, h);
    System.Drawing.Imaging.BitmapData data = bmp.LockBits(rect, System.Drawing.Imaging.ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format24bppRgb);
    int stride = data.Stride;
    byte[] src = new byte[stride * h];
    System.Runtime.InteropServices.Marshal.Copy(data.Scan0, src, 0, src.Length);
    bmp.UnlockBits(data);
    int bpr = (w + 7) / 8;
    System.IO.MemoryStream ms = new System.IO.MemoryStream();
    ms.Write(new byte[]{0x1B,0x40}, 0, 2);
    ms.Write(new byte[]{0x1B,0x70,0x00,0x19,0xFA}, 0, 5);
    ms.Write(new byte[]{0x1D,0x76,0x30,0x00,(byte)(bpr & 0xFF),(byte)((bpr >> 8) & 0xFF),(byte)(h & 0xFF),(byte)((h >> 8) & 0xFF)}, 0, 8);
    for (int y = 0; y < h; y++) {
      for (int bx = 0; bx < bpr; bx++) {
        byte b = 0;
        for (int bit = 0; bit < 8; bit++) {
          int x = bx * 8 + bit;
          if (x < w) {
            int i = y * stride + x * 3;
            double lum = 0.114 * src[i] + 0.587 * src[i + 1] + 0.299 * src[i + 2];
            if (lum < 140) b |= (byte)(0x80 >> bit);
          }
        }
        ms.WriteByte(b);
      }
    }
    ms.Write(new byte[]{0x0A,0x0A,0x0A,0x0A}, 0, 4);
    ms.Write(new byte[]{0x1B,0x70,0x00,0x19,0xFA}, 0, 5);
    ms.Write(new byte[]{0x1D,0x56,0x42,0x00}, 0, 4);
    return ms.ToArray();
  }
}
"@

function Log-Line {
  param([string]$Text)
  $line = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + "  " + $Text
  try { Add-Content -Path $LogFile -Value $line -Encoding UTF8 } catch {}
  Write-Host $line
}

function Write-HttpResponse {
  param($Stream, [int]$Code, [string]$Reason, [string]$Json)
  $body = [System.Text.Encoding]::UTF8.GetBytes($Json)
  $head = "HTTP/1.1 " + $Code + " " + $Reason + "`r`n" +
          "Content-Type: application/json; charset=utf-8`r`n" +
          "Content-Length: " + $body.Length + "`r`n" +
          "Access-Control-Allow-Origin: *`r`n" +
          "Access-Control-Allow-Methods: GET,POST,OPTIONS`r`n" +
          "Access-Control-Allow-Headers: Content-Type`r`n" +
          "Access-Control-Allow-Private-Network: true`r`n" +
          "Access-Control-Max-Age: 600`r`n" +
          "Connection: close`r`n`r`n"
  $hb = [System.Text.Encoding]::ASCII.GetBytes($head)
  $Stream.Write($hb, 0, $hb.Length)
  if ($body.Length -gt 0) { $Stream.Write($body, 0, $body.Length) }
  $Stream.Flush()
}

function Write-TextResponse {
  param($Stream, [int]$Code, [string]$Reason, [string]$Text)
  $body = [System.Text.Encoding]::UTF8.GetBytes($Text)
  $head = "HTTP/1.1 " + $Code + " " + $Reason + "`r`n" +
          "Content-Type: text/plain; charset=utf-8`r`n" +
          "Access-Control-Allow-Origin: *`r`n" +
          "Access-Control-Allow-Methods: GET,POST,OPTIONS`r`n" +
          "Access-Control-Allow-Headers: Content-Type`r`n" +
          "Access-Control-Allow-Private-Network: true`r`n" +
          "Content-Length: " + $body.Length + "`r`n" +
          "Connection: close`r`n`r`n"
  $hb = [System.Text.Encoding]::ASCII.GetBytes($head)
  $Stream.Write($hb, 0, $hb.Length)
  if ($body.Length -gt 0) { $Stream.Write($body, 0, $body.Length) }
  $Stream.Flush()
}

function Ip-ToUInt {
  param([string]$Ip)
  $b = [System.Net.IPAddress]::Parse($Ip).GetAddressBytes()
  $v = [uint64]$b[0] * 16777216 + [uint64]$b[1] * 65536 + [uint64]$b[2] * 256 + [uint64]$b[3]
  return $v
}

function Get-LocalIpInfo {
  $out = @()
  try {
    foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($ni.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
      foreach ($ua in $ni.GetIPProperties().UnicastAddresses) {
        if ($ua.Address.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { continue }
        $m = ""
        try { if ($null -ne $ua.IPv4Mask) { $m = $ua.IPv4Mask.ToString() } } catch { $m = "" }
        $out += (New-Object psobject -Property @{ Ip = $ua.Address.ToString(); Mask = $m; Nic = [string]$ni.Name })
      }
    }
  } catch { }
  return $out
}

function Send-ToTcp {
  param([string]$Ip, [int]$TcpPortNumber, [byte[]]$Bytes, [int]$TimeoutMs = 10000)
  $client = $null
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $iar = $client.BeginConnect($Ip, $TcpPortNumber, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs)) { $client.Close(); return "connect timeout after " + [string][Math]::Round($TimeoutMs / 1000, 1) + "s" }
    $client.EndConnect($iar)
    $stream = $client.GetStream()
    $stream.Write($Bytes, 0, $Bytes.Length)
    $stream.Flush()
    Start-Sleep -Milliseconds 200
    $stream.Close()
    $client.Close()
    return ""
  } catch {
    if ($client -ne $null) { try { $client.Close() } catch {} }
    return $_.Exception.Message
  }
}

function Get-PrinterList {
  $list = @()
  try {
    $list = @(Get-Printer -ErrorAction Stop | ForEach-Object { New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName; Status = [string]$_.PrinterStatus } })
  }
  catch {
    try {
      $list = @(Get-WmiObject -Class Win32_Printer -ErrorAction Stop | ForEach-Object { $st = 'Normal'; try { if ($_.WorkOffline) { $st = 'Offline' } elseif ($_.DetectErrorState) { $st = 'Error' } } catch { $st = 'Normal' }; New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName; Status = $st } })
    }
    catch {
      try {
        $list = @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop | ForEach-Object { $st = 'Normal'; try { if ($_.WorkOffline) { $st = 'Offline' } elseif ($_.DetectErrorState) { $st = 'Error' } } catch { $st = 'Normal' }; New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName; Status = $st } })
      }
      catch { $list = @() }
    }
  }
  return $list
}

function Normalize-QueueName {
  param([string]$Name)
  if ($null -eq $Name) { return "" }
  return (($Name -replace '[\s\-_\.]', '')).ToLower()
}

function Resolve-Queue {
  param([string]$Want)
  $list = Get-PrinterList
  Log-Line ("printers installed: " + $list.Count)
  foreach ($p in $list) {
    Log-Line ("  printer: '" + $p.Name + "' driver='" + $p.Driver + "'")
  }
  if ($list.Count -eq 0) {
    Log-Line "could not enumerate printers - keeping configured name"
    return $Want
  }
  $norm = Normalize-QueueName $Want
  $hits = @($list | Where-Object { (Normalize-QueueName $_.Name) -eq $norm })
  if ($hits.Count -eq 0) {
    $live = Pick-LiveQueue $Want
    if ($live -ne "") {
      Log-Line ("queue '" + $Want + "' is not installed - using live queue '" + $live + "'")
      return $live
    }
    $names = (($list | ForEach-Object { [string]$_.Name }) -join ', ')
    Log-Line ("NO EXACT MATCH for '" + $Want + "' and no live printer. installed: " + $names)
    return $Want
  }
  $choice = $hits[0]
  Log-Line ("resolved queue '" + $Want + "' -> '" + $choice.Name + "' (driver '" + $choice.Driver + "')")
  return [string]$choice.Name
}

function Queue-State {
  param([string]$Name)
  if ($Name -eq "") { return "no name" }
  if ($null -eq $script:QStVal) { $script:QStVal = @{} }
  if ($null -eq $script:QStAt) { $script:QStAt = @{} }
  $qk = Normalize-QueueName $Name
  if ($script:QStVal.ContainsKey($qk) -and $script:QStAt.ContainsKey($qk)) {
    try { if (((Get-Date) - [datetime]$script:QStAt[$qk]).TotalSeconds -lt 30.0) { return [string]$script:QStVal[$qk] } } catch {}
  }
  $list = Get-PrinterList
  if ($list.Count -eq 0) { return "" }
  $norm = Normalize-QueueName $Name
  foreach ($p in $list) {
    if ((Normalize-QueueName ([string]$p.Name)) -ne $norm) { continue }
    $st = ""
    try { $st = [string]$p.Status } catch { $st = "" }
    if ($st -eq "" -or $st -eq "Normal" -or $st -eq "Idle" -or $st -eq "Printing" -or $st -eq "Unknown" -or $st -eq "0" -or $st -eq "3") { $st = "" }
    try { $script:QStAt[$qk] = Get-Date; $script:QStVal[$qk] = $st } catch {}
    return $st
  }
  try { $script:QStAt[$qk] = Get-Date; $script:QStVal[$qk] = "not installed" } catch {}
  return "not installed"
}

function Pick-LiveQueue {
  param([string]$Want)
  $list = Get-PrinterList
  if ($list.Count -eq 0) { return "" }
  $skip = @('microsoft print to pdf', 'microsoft xps', 'onenote', 'fax')
  $cand = @()
  foreach ($p in $list) {
    $n = Normalize-QueueName ([string]$p.Name)
    $virtual = $false
    foreach ($k in $skip) { if ($n.Contains(($k -replace '[\s\-_\.]', ''))) { $virtual = $true } }
    if ($virtual) { continue }
    $cand += [string]$p.Name
  }
  if ($cand.Count -eq 0) { return "" }
  $nw = Normalize-QueueName $Want
  if ($nw -ne "") {
    $pre = $nw
    if ($pre.Length -gt 6) { $pre = $pre.Substring(0, 6) }
    $pref = @($cand | Where-Object { (Normalize-QueueName $_).StartsWith($pre) -and ((Normalize-QueueName $_) -notlike "*copy*") })
    if ($pref.Count -gt 0) { return $pref[0] }
    foreach ($c in $cand) { if ((Normalize-QueueName $c).StartsWith($pre)) { return $c } }
  }
  $plain = @($cand | Where-Object { (Normalize-QueueName $_) -notlike "*copy*" })
  if ($plain.Count -gt 0) { return $plain[0] }
  return $cand[0]
}

function Refresh-Queue {
  param([switch]$Force)
  if ($Force) { $script:QStAt = @{}; $script:QStVal = @{} }
  if ($null -eq $script:QueueAt) { $script:QueueAt = [datetime]::MinValue }
  $age = 99999.0
  try { $age = ((Get-Date) - [datetime]$script:QueueAt).TotalSeconds } catch { $age = 99999.0 }
  if (-not $Force -and $age -lt 30.0) { return }
  $script:QueueAt = Get-Date
  $names = @(Get-PrinterNames)
  $cur = [string]$script:ResolvedQueue
  $ok = $false
  foreach ($n in $names) { if ((Normalize-QueueName $n) -eq (Normalize-QueueName $cur)) { $ok = $true; break } }
  if ($ok) { return }
  $live = Pick-LiveQueue $cur
  if ($live -ne "" -and $live -ne $cur) {
    Log-Line ("queue '" + $cur + "' is gone - using live queue '" + $live + "'")
    $script:ResolvedQueue = $live
  }
}

function Send-ToQueueName {
  param([string]$QueueName, [byte[]]$Bytes)
  if ($QueueName -eq "") { return "no queue name" }
  return [QeshtaRaw]::Send($QueueName, $Bytes)
}

function Resolve-KitchenQueue {
  param([string]$Want)
  if ($Want -ne "") { return (Resolve-Queue $Want) }
  $list = Get-PrinterList
  $hits = @($list | Where-Object { ([string]$_.Name) -match 'kitchen|kitch' })
  if ($hits.Count -gt 0) { return [string]$hits[0].Name }
  $skip = @('microsoft print to pdf', 'microsoft xps', 'onenote', 'fax', 'send to onenote')
  $cust = ''
  try { $cust = Normalize-QueueName ([string]$script:ResolvedQueue) } catch { $cust = '' }
  $cand = @()
  foreach ($p in $list) {
    $n = Normalize-QueueName ([string]$p.Name)
    if ($n -eq $cust) { continue }
    $virtual = $false
    foreach ($k in $skip) { if ($n.Contains($k)) { $virtual = $true } }
    if ($virtual) { continue }
    $cand += [string]$p.Name
  }
  if ($cand.Count -eq 1) { Log-Line ("kitchen queue auto-picked: '" + $cand[0] + "'"); return $cand[0] }
  $names = (($list | ForEach-Object { [string]$_.Name }) -join ', ')
  if ($names -eq "") { $names = "none installed" }
  return "!none:" + $names
}

function Send-Receipt {
  param([byte[]]$Bytes)
  $err = [QeshtaRaw]::Send($script:ResolvedQueue, $Bytes)
  if ($err -ne "" -and $err -match "1801") {
    Log-Line ("OpenPrinter 1801 for '" + $script:ResolvedQueue + "' - re-resolving")
    $script:ResolvedQueue = Resolve-Queue $Queue
    $err = [QeshtaRaw]::Send($script:ResolvedQueue, $Bytes)
  }
  return $err
}

function Ar {
  param([string]$Hex)
  $b = @()
  for ($i = 0; $i -lt $Hex.Length; $i += 2) { $b += [Convert]::ToByte($Hex.Substring($i, 2), 16) }
  return [System.Text.Encoding]::UTF8.GetString([byte[]]$b)
}
$L_BRAND = Ar 'd982d8b4d8b7d8a9'
$L_INV = Ar 'd981d8a7d8aad988d8b1d8a920d8b1d982d985'
$L_PICK = Ar 'd8a7d8b3d8aad984d8a7d985'
$L_DELIV = Ar 'd8aad988d8b5d98ad984'
$L_CALL = Ar 'd8b1d982d98520d8a7d984d986d8afd8a7d8a1'
$L_CASHIER = Ar 'd8a7d984d983d8a7d8b4d98ad8b13a'
$L_SUB = Ar 'd8a7d984d985d8acd985d988d8b9'
$L_DISC = Ar 'd8a7d984d8aed8b5d985'
$L_TOT = Ar 'd8a7d984d8a5d8acd985d8a7d984d98a'
$L_PAY = Ar 'd8a7d984d8afd981d8b93a'
$L_NOTE = Ar 'd985d984d8a7d8add8b8d8a7d8aa3a'
$L_THANKS = Ar 'd8b4d983d8b1d8a7d98b20d984d8b2d98ad8a7d8b1d8aad983d985'
$L_CASH = Ar 'd983d8a7d8b4'
$L_CARD = Ar 'd983d8a7d8b1d8aa'
$L_WALLET = Ar 'd985d8add981d8b8d8a9'
$L_INSTA = Ar 'd8a5d986d8b3d8aad8a720d8a8d8a7d98a'
$L_VODA = Ar 'd981d988d8afd8a7d981d988d98620d983d8a7d8b4'
$L_QTY = Ar 'd8a7d984d983d985d98ad8a9'
$L_PRICE = Ar 'd8a7d984d8b3d8b9d8b1'

function Load-Config {
  $path = Join-Path $PSScriptRoot "bridge.config.json"
  if (-not (Test-Path $path)) {
    $script:Branches = @('146fc296-363d-4f0f-949d-8853630af866')
    $script:Tokens = @{}
    Log-Line "using BUILT-IN config (rez bridge)"
    return [pscustomobject]@{ supabaseUrl = 'https://ndcgsiafpgpzilpvtvbi.supabase.co'; anonKey = 'sb_publishable_8ye8GRgK9sMKGNZLlX0lsA_k2qHsvjO'; branchIds = @('146fc296-363d-4f0f-949d-8853630af866'); pollSeconds = 3; printerQueue = 'XP-80'; lanOnly = $true }
  }
  try {
    $c = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Branches = @()
    if ($c.branchIds) { $script:Branches = @($c.branchIds) }
    elseif ($c.branchId) { $script:Branches = @($c.branchId) }
    $script:Tokens = @{}
    $tokPath = Join-Path $PSScriptRoot "bridge.tokens.json"
    if (Test-Path $tokPath) {
      try {
        $t = Get-Content -Path $tokPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $t.PSObject.Properties) { $script:Tokens[[string]$p.Name] = [string]$p.Value }
        Log-Line ("tokens: " + $script:Tokens.Count + " branch token(s) loaded")
      } catch {
        Log-Line ("tokens parse failed: " + $_.Exception.Message)
      }
    } else {
      Log-Line "tokens: no bridge.tokens.json - requests carry no token"
    }
    Log-Line ("config: branches=" + ($script:Branches -join ",") + " poll=" + $c.pollSeconds + "s")
    return $c
  } catch {
    Log-Line ("config parse failed: " + $_.Exception.Message)
    return $null
  }
}

function Draw-Receipt {
  param($g, $Order, [int]$W)
  $items = @($Order.items)
  $fmtR = New-Object System.Drawing.StringFormat
  $fmtR.FormatFlags = [System.Drawing.StringFormatFlags]::DirectionRightToLeft
  $fmtR.Alignment = [System.Drawing.StringAlignment]::Near
  $fmtC = New-Object System.Drawing.StringFormat
  $fmtC.Alignment = [System.Drawing.StringAlignment]::Center
  $fmtL = New-Object System.Drawing.StringFormat
  $fmtL.Alignment = [System.Drawing.StringAlignment]::Near
  $b40 = New-Object System.Drawing.Font("Tahoma", 40, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $b26 = New-Object System.Drawing.Font("Tahoma", 26, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $r22 = New-Object System.Drawing.Font("Tahoma", 22, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $b60 = New-Object System.Drawing.Font("Tahoma", 60, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $b32 = New-Object System.Drawing.Font("Tahoma", 32, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $b24 = New-Object System.Drawing.Font("Tahoma", 24, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $b22 = New-Object System.Drawing.Font("Tahoma", 22, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $b20 = New-Object System.Drawing.Font("Tahoma", 20, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $r20 = New-Object System.Drawing.Font("Tahoma", 20, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 2)
  $black = [System.Drawing.Brushes]::Black
  $pad = 10
  $y = 10.0

  $g.DrawString($L_BRAND, $b40, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 54)), $fmtC); $y += 56
  if ($Order.branch_name) { $g.DrawString([string]$Order.branch_name, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 32)), $fmtC); $y += 34 }
  $kind = $L_PICK
  if ([string]$Order.order_type -eq "delivery") { $kind = $L_DELIV }
  $showInv = $false
  try { if ($Order.show_invoice -eq $true) { $showInv = $true } } catch { $showInv = $false }
  if ($showInv) {
    $invLine = $L_INV + " " + [string]$Order.order_no + " - " + $kind
    $g.DrawString($invLine, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 32)), $fmtC); $y += 34
  } else {
    $g.DrawString($kind, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 32)), $fmtC); $y += 34
  }
  if ($Order.call_no) {
    $g.DrawString([string]$Order.call_no, $b60, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 72)), $fmtC); $y += 72
    $g.DrawString($L_CALL, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 30)), $fmtC); $y += 32
  }
  $when = ""
  try { $when = ([datetime]$Order.created_at).ToLocalTime().ToString("dd/MM/yyyy hh:mm tt") } catch { $when = [string]$Order.created_at }
  $g.DrawString($when, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 30)), $fmtC); $y += 32
  if ($Order.cashier_name) { $g.DrawString(($L_CASHIER + " " + [string]$Order.cashier_name), $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 30)), $fmtC); $y += 32 }
  $y += 6
  $g.DrawLine($pen, $pad, $y, ($W - $pad), $y); $y += 10

  $inv = [System.Globalization.CultureInfo]::InvariantCulture
  $priceW = 120
  $qtyW = 64
  $qtyX = $pad + $priceW + 12
  $nameX = $qtyX + $qtyW + 12
  $nameW = [single]($W - $pad - $nameX)
  $g.DrawString($L_QTY, $r20, $black, (New-Object System.Drawing.RectangleF($qtyX, $y, $qtyW, 26)), $fmtC)
  $g.DrawString($L_PRICE, $r20, $black, (New-Object System.Drawing.RectangleF($pad, $y, $priceW, 26)), $fmtL)
  $y += 30
  foreach ($it in $items) {
    $name = [string]$it.name
    if ($name -eq "") { continue }
    $q = 1.0
    try { $q = [double]$it.qty } catch { $q = 1.0 }
    $qtyTxt = [string][int][Math]::Round($q)
    if ([Math]::Abs($q - [Math]::Round($q)) -gt 0.001) { $qtyTxt = $q.ToString("0.###", $inv) }
    $pr = 0.0
    try { $pr = [double]$it.price } catch { $pr = 0.0 }
    $lineAmt = 0.0
    try { $lineAmt = [double]$it.line } catch { $lineAmt = 0.0 }
    if ($lineAmt -le 0.0) {
      $eff = $pr
      if ($it.pct -and [double]$it.pct -gt 0) { $eff = $pr * (1.0 - ([double]$it.pct / 100.0)) }
      $lineAmt = $q * $eff
    }
    $priceTxt = $lineAmt.ToString("0.00", $inv)
    $nameFont = $b26
    $hName = 34.0
    $hh = 0.0
    foreach ($f in @($b26, $b24, $b22, $b20)) {
      $hh = 0.0
      try { $hh = [double]($g.MeasureString($name, $f, $nameW).Height) } catch { $hh = 0.0 }
      $nameFont = $f
      $hName = [Math]::Max(30.0, $hh + 4)
      if ($hh -le 64.0) { break }
    }
    $nameOff = [single]([Math]::Max(0, ($hName - $hh) / 2))
    $numOff = [single]([Math]::Max(0, ($hName - 32) / 2))
    $g.DrawString($name, $nameFont, $black, (New-Object System.Drawing.RectangleF($nameX, ($y + $nameOff), $nameW, ([single]$hName))), $fmtR)
    $g.DrawString($qtyTxt, $b26, $black, (New-Object System.Drawing.RectangleF($qtyX, ($y + $numOff), $qtyW, ([single]$hName))), $fmtC)
    $g.DrawString($priceTxt, $b26, $black, (New-Object System.Drawing.RectangleF($pad, ($y + $numOff), $priceW, ([single]$hName))), $fmtL)
    $y += $hName + 6
  }
  $y += 4
  $g.DrawLine($pen, $pad, $y, ($W - $pad), $y); $y += 10

  $g.DrawString($L_SUB, $r22, $black, (New-Object System.Drawing.RectangleF($pad, $y, ($W - 2 * $pad - 150), 30)), $fmtR)
  $g.DrawString(([string]$Order.subtotal), $r22, $black, (New-Object System.Drawing.RectangleF(($W - $pad - 150), $y, 150, 30)), $fmtL); $y += 30
  if ([double]$Order.discount_total -gt 0) {
    $g.DrawString($L_DISC, $r22, $black, (New-Object System.Drawing.RectangleF($pad, $y, ($W - 2 * $pad - 150), 30)), $fmtR)
    $g.DrawString(([string]$Order.discount_total), $r22, $black, (New-Object System.Drawing.RectangleF(($W - $pad - 150), $y, 150, 30)), $fmtL); $y += 30
  }
  $totText = [string]$Order.total + " EGP"
  $totW = 240
  $hTot = 44.0
  try { $hTot = [Math]::Max(44.0, [double]($g.MeasureString($totText, $b32, [single]$totW).Height) + 6) } catch { $hTot = 44.0 }
  $g.DrawString($L_TOT, $b32, $black, (New-Object System.Drawing.RectangleF($pad, $y, ($W - 2 * $pad - $totW - 10), ([single]$hTot))), $fmtR)
  $g.DrawString($totText, $b32, $black, (New-Object System.Drawing.RectangleF(($W - $pad - $totW), $y, $totW, ([single]$hTot))), $fmtL)
  $y += $hTot
  $payAr = $L_CASH
  if ([string]$Order.payment_method -eq "card") { $payAr = $L_CARD }
  elseif ([string]$Order.payment_method -eq "wallet") { $payAr = $L_WALLET }
  elseif ([string]$Order.payment_method -eq "instapay") { $payAr = $L_INSTA }
  elseif ([string]$Order.payment_method -eq "vodafone") { $payAr = $L_VODA }
  $g.DrawString(($L_PAY + " " + $payAr), $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 30)), $fmtC); $y += 34
  if ($Order.notes) {
    $noteText = $L_NOTE + " " + [string]$Order.notes
    $hNote = 40.0
    try { $hNote = [Math]::Max(34.0, [double]($g.MeasureString($noteText, $r22, [single]($W - 2 * $pad)).Height) + 6) } catch { $hNote = 60.0 }
    $g.DrawString($noteText, $r22, $black, (New-Object System.Drawing.RectangleF($pad, $y, ($W - 2 * $pad), ([single]$hNote))), $fmtR)
    $y += $hNote
  }
  $g.DrawLine($pen, $pad, $y, ($W - $pad), $y); $y += 10
  $g.DrawString($L_THANKS, $r22, $black, (New-Object System.Drawing.RectangleF(0, $y, $W, 30)), $fmtC); $y += 40
  return [double]$y
}

function New-ReceiptBitmap {
  param($Order)
  Add-Type -AssemblyName System.Drawing
  $W = 576
  $need = 900.0
  $tmp = $null
  $gt = $null
  try {
    $tmp = New-Object System.Drawing.Bitmap($W, 200)
    $gt = [System.Drawing.Graphics]::FromImage($tmp)
    $gt.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
    $res = @(Draw-Receipt $gt $Order $W)
    if ($res.Count -gt 0) { $need = [double]$res[$res.Count - 1] }
  } catch {
    Log-Line ("receipt measure failed: " + $_.Exception.Message)
    $need = 900.0
  } finally {
    if ($null -ne $gt) { try { $gt.Dispose() } catch {} }
    if ($null -ne $tmp) { try { $tmp.Dispose() } catch {} }
  }
  $H = [int][Math]::Ceiling([double]$need) + 40
  if ($H -lt 300) { $H = 300 }
  if ($H -gt 4000) { $H = 4000 }
  $bmp = New-Object System.Drawing.Bitmap($W, $H)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.Clear([System.Drawing.Color]::White)
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
  try { Draw-Receipt $g $Order $W | Out-Null } catch { Log-Line ("receipt draw failed: " + $_.Exception.Message) }
  $g.Dispose()
  return $bmp
}

function Branch-Token {
  param([string]$Branch)
  try {
    if ($script:Tokens -and $script:Tokens.ContainsKey([string]$Branch)) { return [string]$script:Tokens[[string]$Branch] }
  } catch {}
  return ""
}
function Token-Field {
  param([string]$Branch)
  $t = Branch-Token ([string]$Branch)
  if ($t -eq "") { return "" }
  return ',"p_token":"' + $t + '"'
}

function Mark-Printed {
  param([string]$OrderId, [string]$Branch)
  if (-not $script:Cfg) { return }
  $body = '{"p_order":"' + $OrderId + '"' + (Token-Field $Branch) + '}'
  $url = $script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_mark_printed'
  try {
    Invoke-RestMethod -Uri $url -Method Post -Body $body -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10 | Out-Null
  } catch {
    Log-Line ("mark printed failed for " + $OrderId + ": " + $_.Exception.Message)
  }
}

function Test-Tcp {
  param([string]$Ip, [int]$Port, [int]$TimeoutMs = 10000)
  $c = $null
  try {
    $c = New-Object System.Net.Sockets.TcpClient
    $iar = $c.BeginConnect($Ip, $Port, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs)) { $c.Close(); return "timeout after " + [string][Math]::Round($TimeoutMs / 1000, 1) + "s" }
    $c.EndConnect($iar)
    $c.Close()
    return ""
  } catch {
    if ($null -ne $c) { try { $c.Close() } catch {} }
    return $_.Exception.Message
  }
}

function Wake-Printer {
  param([string]$Tag = "")
  if ($script:PrinterAwake) { return $true }
  try {
    Log-Line ("JOB " + $Tag + " printer is marked asleep - waking it")
    for ($w = 0; $w -lt 4; $w++) {
      Keep-Alive -Force
      if ($script:PrinterAwake) { Log-Line ("JOB " + $Tag + " printer answered - sending now"); return $true }
      Start-Sleep -Milliseconds 800
    }
  } catch { }
  return $false
}
function Send-Fast {
  param([string]$Ip, [byte[]]$Bytes, [string]$Tag = "")
  $e = Send-ToTcp $Ip 9100 $Bytes
  if ($e -eq "") { return "" }
  if (-not $script:PrinterAwake) {
    [void](Wake-Printer $Tag)
    $e2 = Send-ToTcp $Ip 9100 $Bytes
    if ($e2 -eq "") { return "" }
    return ($e + " | retry: " + $e2)
  }
  return $e
}
function Keep-Alive {
  param([switch]$Force)
  if ($null -eq $script:KeepAt) { $script:KeepAt = [datetime]::MinValue }
  if ($null -eq $script:PrinterAwake) { $script:PrinterAwake = $true }
  $age = 99999.0
  try { $age = ((Get-Date) - [datetime]$script:KeepAt).TotalSeconds } catch { $age = 99999.0 }
  $gap = 45.0
  if (-not $script:PrinterAwake) { $gap = 10.0 }
  if (-not $Force -and $age -lt $gap) { return }
  $script:KeepAt = Get-Date
  $ip = First-PrinterIp
  if ($ip -eq "") { return }
  $probe = [byte[]](16, 4, 1)
  $e = ""
  try { $e = Send-ToTcp $ip 9100 $probe 600 } catch { $e = $_.Exception.Message }
  if ($e -eq "") {
    if (-not $script:PrinterAwake) { Log-Line ("keep-alive: printer " + $ip + " answered again") }
    $script:PrinterAwake = $true
  } else {
    if ($script:PrinterAwake) { Log-Line ("keep-alive: printer " + $ip + " did not answer (" + $e + ") - marked asleep, will retry every 10s") }
    $script:PrinterAwake = $false
  }
}

function Get-PrinterNames {
  $list = Get-PrinterList
  $out = @()
  foreach ($p in $list) { $n = [string]$p.Name; if ($n -ne "") { $out = $out + $n } }
  return $out
}

function JStr {
  param([string]$s)
  return (ConvertTo-Json -InputObject ([string]$s) -Compress)
}

function Send-Beat {
  param([string]$Branch, [string]$Ip, [bool]$Ok, [string]$Err)
  if (-not $script:Cfg) { return }
  if ($Branch -eq "") { return }
  try {
    $names = @(Get-PrinterNames)
    $hostName = ""
    try { $hostName = [string]$env:COMPUTERNAME } catch { $hostName = "" }
    $parts = @()
    foreach ($n in $names) { $parts = $parts + (JStr $n) }
    $pj = "[" + ($parts -join ",") + "]"
    $okJson = "false"
    if ($Ok) { $okJson = "true" }
    $lip = ""
    try { foreach ($x in @(Get-LocalIpInfo)) { if ($x.Ip -and $x.Ip -notlike "127.*") { $lip = [string]$x.Ip; break } } } catch { $lip = "" }
    $payload = '{"p_branch":"' + $Branch + '","p_ip":' + (JStr $Ip) + ',"p_ok":' + $okJson + ',"p_error":' + (JStr $Err) + ',"p_printers":' + $pj + ',"p_host":' + (JStr $hostName) + ',"p_local_ip":' + (JStr $lip) + '}'
    Invoke-RestMethod -Uri ($script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_bridge_beat') -Method Post -Body $payload -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10 | Out-Null
  } catch { }
}

function Refresh-BranchPrinters {
  param([switch]$Force)
  if (-not $script:Cfg) { return }
  if ($null -eq $script:BranchIp) { $script:BranchIp = @{} }
  if ($null -eq $script:BranchIpAt) { $script:BranchIpAt = @{} }
  $now = Get-Date
  $url = $script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_branch_printer'
  foreach ($br in @($script:Branches)) {
    if (-not $br) { continue }
    $have = $script:BranchIp.ContainsKey($br)
    $age = 9999.0
    if ($have) { try { $age = ($now - $script:BranchIpAt[$br]).TotalSeconds } catch { $age = 9999.0 } }
    if ($have -and -not $Force -and $age -lt 300.0) { continue }
    $body = '{"p_branch":"' + [string]$br + '"}'
    try {
      $ip = [string](Invoke-RestMethod -Uri $url -Method Post -Body $body -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10)
      $script:BranchIp[$br] = $ip
      $script:BranchIpAt[$br] = $now
      if ($ip -ne "") { Log-Line ("branch " + [string]$br + " printer IP: " + $ip + " (LAN 9100)") }
      else { Log-Line ("branch " + [string]$br + " printer IP: empty (Windows queue)") }
    } catch {
      $script:BranchIpAt[$br] = $now
      Log-Line ("printer settings read failed for " + [string]$br + ": " + $_.Exception.Message)
    }
  }
}

function First-PrinterIp {
  if ($null -eq $script:BranchIp) { return "" }
  foreach ($k in @($script:BranchIp.Keys)) {
    $v = [string]$script:BranchIp[$k]
    if ($v -ne "") { return $v }
  }
  return ""
}

function Poll-Orders {
  if (-not $script:Cfg) { return }
  if ($null -eq $script:Skip) { $script:Skip = @{} }
  if ($null -eq $script:Tries) { $script:Tries = @{} }
  if ($null -eq $script:Done) { $script:Done = @{} }
  $url = $script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_print_queue'
  foreach ($br in @($script:Branches)) {
    if (-not $br) { continue }
    $body = '{"p_branch":"' + [string]$br + '","p_limit":5' + (Token-Field ([string]$br)) + '}'
    $orders = $null
    try {
      $orders = Invoke-RestMethod -Uri $url -Method Post -Body $body -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 12
    } catch {
      Log-Line ("POLL failed for " + [string]$br + ": " + $_.Exception.Message)
      continue
    }
    foreach ($o in @($orders)) {
      $id = ""
      try { $id = [string]$o.id } catch { $id = "" }
      if ($id -eq "") { continue }
      if ($script:Done.ContainsKey($id)) { continue }
      if ($script:Skip.ContainsKey($id)) { continue }
      $no = "?"
      try { $no = [string]$o.order_no } catch { $no = "?" }
      try {
        $bmp = New-ReceiptBitmap $o
        $bytes = [QeshtaRaw]::EscPosFromBitmap($bmp)
        try { $bmp.Dispose() } catch {}
        $ip = ""
        try { $ip = [string]$o.branch_printer_ip } catch { $ip = "" }
        $ip = $ip.Trim()
        $err = ""
        $via = "queue"
        if ($ip -ne "") {
          $via = "LAN " + $ip + ":9100"
          $err = Send-Fast $ip $bytes "sale"
          if ($err -ne "" -and -not $script:LanOnly) {
            Log-Line ("ORDER " + $no + " (" + $id + ") " + $via + " failed: " + $err + " - falling back to Windows queue")
            $via = "queue " + $script:ResolvedQueue + " (LAN failed)"
            $err = Send-Receipt $bytes
          } elseif ($err -ne "") {
            Log-Line ("ORDER " + $no + " (" + $id + ") " + $via + " failed: " + $err + " - lanOnly is ON, no queue fallback")
          }
        } elseif ($script:LanOnly) {
          $via = "none"
          $err = "lanOnly is ON but this branch has no printer IP"
        } else {
          $err = Send-Receipt $bytes
        }
        if ($err -eq "") {
          $script:Done[$id] = $true
          $script:Printed = $script:Printed + 1
          Mark-Printed $id ([string]$br)
          Send-Beat ([string]$br) $ip $true ""
          Log-Line ("ORDER " + $no + " (" + $id + ") printed " + $bytes.Length + " bytes via " + $via)
        }
        else {
          $n = 0
          if ($script:Tries.ContainsKey($id)) { $n = [int]$script:Tries[$id] }
          $n = $n + 1
          $script:Tries[$id] = $n
          if ($n -ge 3) {
            $script:Skip[$id] = $true
            Log-Line ("ORDER " + $no + " (" + $id + ") GAVE UP after " + $n + " tries: " + $err)
            try {
              $ejson = ConvertTo-Json ([string]$err) -Compress
              $fb = '{"p_order":"' + $id + '","p_error":' + $ejson + (Token-Field ([string]$br)) + '}'
              Invoke-RestMethod -Uri ($script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_mark_print_failed') -Method Post -Body $fb -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10 | Out-Null
              Log-Line ("ORDER " + $no + " (" + $id + ") recorded FAILED in the database")
            } catch { Log-Line ("order fail report failed " + $id + ": " + $_.Exception.Message) }
          }
          else { Log-Line ("ORDER " + $no + " (" + $id + ") print failed (try " + $n + "): " + $err) }
          if ($ip -ne "") { Send-Beat ([string]$br) $ip $false ([string]$err) }
        }
      } catch {
        $n = 0
        if ($script:Tries.ContainsKey($id)) { $n = [int]$script:Tries[$id] }
        $n = $n + 1
        $script:Tries[$id] = $n
        $msg = [string]$_.Exception.Message
        if ($n -ge 3) { $script:Skip[$id] = $true; Log-Line ("ORDER " + $no + " (" + $id + ") GAVE UP after " + $n + " render errors: " + $msg) }
        else { Log-Line ("ORDER " + $no + " (" + $id + ") render failed (try " + $n + "): " + $msg) }
      }
    }
  }
}


function Poll-Jobs {
  if (-not $script:Cfg) { return }
  $script:JobBatch = 0
  if ($null -eq $script:JobDone) { $script:JobDone = @{} }
  if ($null -eq $script:JobTries) { $script:JobTries = @{} }
  if ($null -eq $script:JobWait) { $script:JobWait = @{} }
  $script:MaxJobTries = 3
  try { Add-Type -AssemblyName System.Drawing } catch {}
  $url = $script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_bridge_jobs'
  foreach ($br in @($script:Branches)) {
    if (-not $br) { continue }
    $body = '{"p_branch":"' + [string]$br + '","p_limit":6' + (Token-Field ([string]$br)) + '}'
    $jobs = $null
    try {
      $jobs = Invoke-RestMethod -Uri $url -Method Post -Body $body -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 12
    } catch {
      Log-Line ("JOBPOLL failed for " + [string]$br + ": " + $_.Exception.Message)
      continue
    }
    foreach ($j in @($jobs)) {
      $jid = ""
      try { $jid = [string]$j.id } catch { $jid = "" }
      if ($jid -eq "") { continue }
      if ($script:JobDone.ContainsKey($jid)) { continue }
      if ($script:JobWait.ContainsKey($jid)) {
        $wnext = [datetime]::MinValue
        try { $wnext = [datetime]$script:JobWait[$jid] } catch { $wnext = [datetime]::MinValue }
        if ((Get-Date) -lt $wnext) { continue }
      }
      $kind = "job"
      try { $kind = [string]$j.kind } catch { $kind = "job" }
      try {
        $b64 = [string]$j.raster_b64
        if ($kind -eq "drawer") {
          $dpin = 2
          try { if ($null -ne $j.drawer_pin) { $dpin = [int]$j.drawer_pin } } catch { $dpin = 2 }
          $dpulse = 0
          if ($dpin -eq 5) { $dpulse = 1 }
          $bytes = [byte[]](27,112,$dpulse,25,250)
          Log-Line ("JOB drawer (" + $jid + ") pulse pin " + $dpin + " connector " + $dpulse)
        }
        else {
          if ($b64 -eq "") { continue }
          $raw = [Convert]::FromBase64String($b64)
          $ms = New-Object System.IO.MemoryStream(,$raw)
          $bmp = [System.Drawing.Image]::FromStream($ms)
          $bytes = [QeshtaRaw]::EscPosFromBitmap($bmp)
          try { $bmp.Dispose() } catch {}
          try { $ms.Dispose() } catch {}
        }
        $ip = ""
        try { $ip = [string]$j.printer_ip } catch { $ip = "" }
        $ip = $ip.Trim()
        if ($ip -eq "") { try { $ip = [string]$script:BranchIp[[string]$br] } catch { $ip = "" } }
        $err = ""
        $via = "queue"
        if ($kind -eq "drawer") {
          try { Refresh-Queue } catch {}
          try { $dst = Queue-State ([string]$script:ResolvedQueue); if ($dst -ne "") { Log-Line ("JOB drawer (" + $jid + ") queue '" + $script:ResolvedQueue + "' is '" + $dst + "'") } } catch {}
          if ($ip -ne "") {
            $via = "LAN " + $ip + ":9100"
            $err = Send-Fast $ip $bytes $kind
            if ($err -ne "" -and -not $script:LanOnly) {
              Log-Line ("JOB drawer (" + $jid + ") LAN " + $ip + " failed: " + $err + " - sending the pulse through the Windows queue")
              $via = "queue " + $script:ResolvedQueue + " (drawer pulse)"
              $err = Send-Receipt $bytes
            } elseif ($err -ne "") {
              Log-Line ("JOB drawer (" + $jid + ") LAN " + $ip + " failed: " + $err + " - lanOnly is ON, no queue fallback")
            }
          } else {
            $err = Send-Receipt $bytes
          }
          if ($err -ne "" -and -not $script:LanOnly) {
            foreach ($dq in @(Get-PrinterNames)) {
              if ($dq -eq "") { continue }
              $e3 = Send-ToQueueName $dq $bytes
              if ($e3 -eq "") { $err = ""; $via = "queue " + $dq + " (drawer fallback)"; Log-Line ("JOB drawer (" + $jid + ") opened on '" + $dq + "'"); break }
              $err = $err + " | " + $dq + ": " + $e3
            }
          }
        }
        else {
          try { Refresh-Queue } catch {}
          $qname = ""
          try { $qname = [string]$j.printer_name } catch { $qname = "" }
          $qname = $qname.Trim()
          if ($qname -eq "" -and $kind -eq "kitchen") { $qname = Resolve-KitchenQueue "" }
          if ($qname -eq "" -and $kind -ne "kitchen") { $qname = [string]$script:ResolvedQueue }
          $missing = ""
          if ($qname -like "!none:*") {
            $missing = "kitchen printer not found; windows queues: " + $qname.Substring(6)
            $qname = ""
          }
          if ($qname -ne "") {
            $qres = $qname
            if ($qres -ne $script:ResolvedQueue) { $qres = Resolve-Queue $qname }
            $qst = ""
            try { $qst = Queue-State $qres } catch { $qst = "" }
            $err = ""
            if ($qst -ne "" -and $ip -ne "") {
              Log-Line ("JOB " + $kind + " (" + $jid + ") queue '" + $qres + "' is '" + $qst + "' - trying LAN " + $ip + " first")
              $via = "LAN " + $ip + ":9100"
              $err = Send-Fast $ip $bytes $kind
              if ($err -ne "") {
                $err = "queue '" + $qres + "' " + $qst + " | LAN " + $ip + ": " + $err
                Log-Line ("JOB " + $kind + " (" + $jid + ") LAN failed too - trying the queue anyway")
                $e4 = Send-ToQueueName $qres $bytes
                if ($e4 -eq "") { $err = ""; $via = "queue " + $qres + " (state " + $qst + ")" }
                else { $err = $err + " | queue: " + $e4 }
              }
            }
            elseif ($qst -ne "" -and $ip -eq "") {
              $via = "queue " + $qres + " (state " + $qst + ")"
              $err = "queue '" + $qres + "' is " + $qst + " and there is no printer IP to fall back on"
            }
            else {
              $via = "queue " + $qres
              $err = Send-ToQueueName $qres $bytes
            }
            if ($err -ne "") {
              Log-Line ("JOB " + $kind + " (" + $jid + ") queue '" + $qres + "' failed: " + $err + " - going straight to LAN")
              try { Refresh-Queue -Force } catch {}
              if ($ip -ne "") {
                $via = "LAN " + $ip + ":9100"
                $e2 = Send-Fast $ip $bytes $kind
                if ($e2 -eq "") { $err = "" } else { $err = $err + " | LAN " + $ip + ": " + $e2 }
              }
            }
          }
          else {
            if ($ip -ne "") {
              $via = "LAN " + $ip + ":9100"
              $err = Send-Fast $ip $bytes $kind
            } else {
              $err = "no printer configured"
            }
            if ($missing -ne "") { $err = $err + " | " + $missing }
          }
        }
        if ($err -eq "") {
          $script:JobDone[$jid] = $true
          $script:Printed = $script:Printed + 1
          try { $script:JobBatch = [int]$script:JobBatch + 1 } catch { $script:JobBatch = 1 }
          $bd = '{"p_job":"' + $jid + '"' + (Token-Field ([string]$br)) + '}'
          try {
            Invoke-RestMethod -Uri ($script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_bridge_job_done') -Method Post -Body $bd -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10 | Out-Null
          } catch {
            Log-Line ("job mark failed " + $jid + ": " + $_.Exception.Message)
          }
          Log-Line ("JOB " + $kind + " (" + $jid + ") printed " + $bytes.Length + " bytes via " + $via)
        } else {
          $n = 0
          if ($script:JobTries.ContainsKey($jid)) { $n = [int]$script:JobTries[$jid] }
          $n = $n + 1
          $script:JobTries[$jid] = $n
          if ($n -lt [int]$script:MaxJobTries) {
            $script:JobWait[$jid] = (Get-Date).AddSeconds(20)
            Log-Line ("JOB " + $kind + " (" + $jid + ") print failed (try " + $n + " of " + $script:MaxJobTries + "), retrying in 20s: " + $err)
          } else {
            Log-Line ("JOB " + $kind + " (" + $jid + ") print failed after " + $n + " tries: " + $err)
            $script:JobDone[$jid] = $true
            if ($script:JobWait.ContainsKey($jid)) { $script:JobWait.Remove($jid) }
            try {
              $ejson = ConvertTo-Json ([string]$err) -Compress
              $fb = '{"p_job":"' + $jid + '","p_error":' + $ejson + (Token-Field ([string]$br)) + '}'
              Invoke-RestMethod -Uri ($script:Cfg.supabaseUrl + '/rest/v1/rpc/pos_bridge_job_fail') -Method Post -Body $fb -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10 | Out-Null
            } catch {
              Log-Line ("job fail report failed " + $jid + ": " + $_.Exception.Message)
            }
          }
        }
      } catch {
        Log-Line ("JOB " + $kind + " (" + $jid + ") decode failed: " + $_.Exception.Message)
      }
    }
  }
}

function New-TestReceipt {
  Add-Type -AssemblyName System.Drawing
  $W = 576
  $H = 400
  $bmp = New-Object System.Drawing.Bitmap($W, $H)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.Clear([System.Drawing.Color]::White)
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
  $fmt = New-Object System.Drawing.StringFormat
  $fmt.FormatFlags = [System.Drawing.StringFormatFlags]::DirectionRightToLeft
  $fmt.Alignment = [System.Drawing.StringAlignment]::Near
  $fmt.LineAlignment = [System.Drawing.StringAlignment]::Near
  $big = New-Object System.Drawing.Font("Tahoma", 40, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $mid = New-Object System.Drawing.Font("Tahoma", 26, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $small = New-Object System.Drawing.Font("Tahoma", 22, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $black = [System.Drawing.Brushes]::Black
  # brand name (Arabic, bytes below)
  $t1 = [System.Text.Encoding]::UTF8.GetString([byte[]]@(0xD9,0x82,0xD8,0xB4,0xD8,0xB7,0xD8,0xA9))
  # test line (Arabic, bytes below)
  $t2 = [System.Text.Encoding]::UTF8.GetString([byte[]]@(0xD8,0xAA,0xD8,0xAC,0xD8,0xB1,0xD8,0xA8,0xD8,0xA9,0x20,0xD8,0xB7,0xD8,0xA8,0xD8,0xA7,0xD8,0xB9,0xD8,0xA9))
  $t3 = [System.Text.Encoding]::UTF8.GetString([byte[]]@(0xD8,0xA7,0xD9,0x84,0xD9,0x85,0xD8,0xAF,0xD9,0x8A,0xD9,0x86,0xD8,0xA9))
  $g.DrawString($t1, $big, $black, (New-Object System.Drawing.RectangleF(8, 10, ($W - 16), 60)), $fmt)
  $g.DrawString($t2, $mid, $black, (New-Object System.Drawing.RectangleF(8, 80, ($W - 16), 50)), $fmt)
  $g.DrawString($t3, $small, $black, (New-Object System.Drawing.RectangleF(8, 140, ($W - 16), 40)), $fmt)
  $g.DrawString("1234.50", $small, $black, (New-Object System.Drawing.RectangleF(8, 190, ($W - 16), 40)), $fmt)
  $g.DrawString("XP-80 OK", $small, $black, (New-Object System.Drawing.RectangleF(8, 240, ($W - 16), 40)), $fmt)
  $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 2)
  $g.DrawLine($pen, 8, 300, ($W - 8), 300)
  $g.DrawString("Qeshta bridge test", $small, $black, (New-Object System.Drawing.RectangleF(8, 320, ($W - 16), 40)), $fmt)
  $g.Dispose()
  return [QeshtaRaw]::EscPosFromBitmap($bmp)
}

try {
  $awake = [QeshtaRaw]::SetThreadExecutionState([System.UInt32]2147483649)
  Log-Line ("keep-awake requested (SetThreadExecutionState 0x80000001 as UInt32) -> " + $awake)
} catch { Log-Line ("keep-awake failed: " + $_.Exception.Message) }

if ($SelfTest) {
  Write-Host ""
  Write-Host "=== Qeshta bridge self-test ==="
  $cfg2 = Load-Config
  if (-not $cfg2) { Write-Host "FAIL: bridge.config.json is missing next to the script"; Read-Host "Press Enter"; exit 1 }
  $script:Headers = @{ apikey = [string]$cfg2.anonKey; Authorization = ('Bearer ' + [string]$cfg2.anonKey) }
  try { if ($null -ne $cfg2.lanOnly) { $script:LanOnly = [bool]$cfg2.lanOnly } } catch {}
  Write-Host ("1) config: branches=" + (@($script:Branches) -join ",") + "  poll=" + [string]$cfg2.pollSeconds + "s  lanOnly=" + [string]$script:LanOnly)
  $okAll = $true
  foreach ($br in @($script:Branches)) {
    $ip = ""
    try {
      $body = '{"p_branch":"' + [string]$br + '"}'
      $ip = [string](Invoke-RestMethod -Uri ($cfg2.supabaseUrl + '/rest/v1/rpc/pos_branch_printer') -Method Post -Body $body -ContentType 'application/json' -Headers $script:Headers -TimeoutSec 10)
    } catch {
      Write-Host ("2) server: FAILED - " + $_.Exception.Message)
      $okAll = $false
    }
    if ($ip -eq "") { Write-Host ("2) branch " + $br + ": no printer IP saved on the server"); continue }
    Write-Host ("2) branch " + $br + " -> printer IP " + $ip)
    $ce = Test-Tcp $ip 9100
    if ($ce -eq "") { Write-Host ("3) printer " + $ip + ":9100 -> ANSWERED (direct LAN printing will work)") }
    else { Write-Host ("3) printer " + $ip + ":9100 -> NO ANSWER (" + $ce + ")"); $okAll = $false }
  }
  try {
    $names = @(Get-PrinterNames)
    Write-Host ("4) Windows queues on this PC: " + ($names -join " | "))
    $q = Resolve-Queue $Queue
    Write-Host ("5) queue the bridge would use as backup: '" + $q + "'")
  } catch { Write-Host ("4) could not list Windows queues: " + $_.Exception.Message) }
  if ($okAll) { Write-Host "RESULT: OK - now run start-bridge.cmd" }
  else { Write-Host "RESULT: a problem is shown above - send a photo of this window" }
  Read-Host "Press Enter to close"
  exit 0
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Log-Line ("BRIDGE STARTED on port " + $Port + " | queue=" + $Queue + " | tcp=" + $TcpIp + ":" + $TcpPort)
$script:ResolvedQueue = Resolve-Queue $Queue
Log-Line ("using queue: " + $script:ResolvedQueue)

function Decode-Chunked {
  param([string]$Raw)
  $out = New-Object System.IO.MemoryStream
  $pos = 0
  while ($pos -lt $Raw.Length) {
    $lineEnd = $Raw.IndexOf("`r`n", $pos)
    if ($lineEnd -lt 0) { break }
    $sizeLine = $Raw.Substring($pos, $lineEnd - $pos)
    $sizeHex = ($sizeLine -split ";")[0].Trim()
    $size = 0
    try { $size = [Convert]::ToInt32($sizeHex, 16) } catch { break }
    $pos = $lineEnd + 2
    if ($size -le 0) { break }
    if (($pos + $size) -gt $Raw.Length) { break }
    $chunk = [System.Text.Encoding]::ASCII.GetBytes($Raw.Substring($pos, $size))
    $out.Write($chunk, 0, $chunk.Length)
    $pos = $pos + $size + 2
  }
  return $out.ToArray()
}

# ---- auto-print (polling) setup -------------------------------------------
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
$script:PollSeconds = 1
$script:lastPoll = (Get-Date).AddSeconds(-10)
$script:Skip = @{}
$script:Tries = @{}
$script:Done = @{}
$script:LastErr = ""
$script:LastErrAt = Get-Date
$script:BranchIp = @{}
$script:BranchIpAt = @{}
$script:Printed = 0
$script:LastBeat = Get-Date
$script:ErrRepeat = 0
$script:PrinterAwake = $true
$script:LanOnly = $false
$script:KeepAt = [datetime]::MinValue
$script:Headers = @{}
$script:Cfg = Load-Config
if ($script:Cfg) {
  $script:Headers = @{ apikey = [string]$script:Cfg.anonKey; Authorization = ('Bearer ' + [string]$script:Cfg.anonKey) }
  $wantPoll = 0
  try { $wantPoll = [int]$script:Cfg.pollSeconds } catch { $wantPoll = 0 }
  if ($wantPoll -ge 1) { $script:PollSeconds = $wantPoll }
  $brList = @($script:Branches)
  Log-Line ("auto-print ON: every " + $script:PollSeconds + "s, branches=" + ($brList -join ","))
  try { if ($script:Cfg.printerQueue) { $Queue = [string]$script:Cfg.printerQueue } } catch {}
  try { if ($null -ne $script:Cfg.lanOnly) { $script:LanOnly = [bool]$script:Cfg.lanOnly } } catch {}
  Log-Line ("queue setting: '" + $Queue + "' | lanOnly=" + [string]$script:LanOnly)
} else {
  Log-Line "auto-print OFF: no bridge.config.json next to the script"
}

while ($true) {
  $client = $null
  try {
    if ($null -eq $script:lastPoll) { $script:lastPoll = (Get-Date).AddSeconds(-$script:PollSeconds) }
    $elapsed = 0.0
    try { $elapsed = ((Get-Date) - $script:lastPoll).TotalSeconds } catch { $elapsed = [double]$script:PollSeconds }
    if ($elapsed -ge $script:PollSeconds) {
      $script:lastPoll = Get-Date
      Refresh-BranchPrinters
      Poll-Jobs
      if ($script:JobBatch -gt 0) { $script:lastPoll = Get-Date }
      Poll-Orders
      try { Keep-Alive } catch {}
      $hb = 0.0
      try { $hb = ((Get-Date) - $script:LastBeat).TotalSeconds } catch { $hb = 9999.0 }
      if ($hb -ge 120.0) {
        $script:LastBeat = Get-Date
        $ipShow = First-PrinterIp
        if ($ipShow -eq "") { $ipShow = "queue " + $script:ResolvedQueue }
        Log-Line ("alive - printed this session: " + $script:Printed + " - printer: " + $ipShow)
        foreach ($br2 in @($script:Branches)) {
          if (-not $br2) { continue }
          $ip2 = ""
          try { $ip2 = [string]$script:BranchIp[$br2] } catch { $ip2 = "" }
          if ($ip2 -ne "") {
            $te = Test-Tcp $ip2 9100
            if ($te -eq "") { Send-Beat ([string]$br2) $ip2 $true "" }
            else { Send-Beat ([string]$br2) $ip2 $false ("9100: " + $te) }
          } else {
            Send-Beat ([string]$br2) "" $true ""
          }
        }
      }
    }
    if (-not $listener.Server.Poll(200000, [System.Net.Sockets.SelectMode]::SelectRead)) { continue }
    $client = $listener.AcceptTcpClient()
    $remote = "?"
    try { $remote = [string]$client.Client.RemoteEndPoint } catch {}
    $stream = $client.GetStream()
    $buf = New-Object byte[] 65536
    $ms = New-Object System.IO.MemoryStream
    $headerDone = $false
    $chunked = $false
    $contentLength = 0
    $complete = $false
    $idle = $false
    $tooBig = $false
    $closedEarly = $false
    $started = Get-Date
    $lastData = Get-Date
    $firstByteDeadline = $started.AddMilliseconds(1500)

    while (-not $complete) {
      if ($stream.DataAvailable) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { $closedEarly = $true; break }
        $ms.Write($buf, 0, $n)
        $lastData = Get-Date
      }
      else {
        if ($ms.Length -eq 0) {
          if ((Get-Date) -gt $firstByteDeadline) { $idle = $true; break }
        }
        elseif (((Get-Date) - $lastData).TotalSeconds -gt 8) { break }
        if (((Get-Date) - $started).TotalSeconds -gt 30) { break }
        Start-Sleep -Milliseconds 10
        continue
      }
      $all0 = $ms.ToArray()
      if ($all0.Length -gt $MaxBody) { $tooBig = $true; break }
      $text0 = [System.Text.Encoding]::ASCII.GetString($all0)
      $h0 = $text0.IndexOf("`r`n`r`n")
      if ($h0 -lt 0) { continue }
      if (-not $headerDone) {
        $headerDone = $true
        $headText = $text0.Substring(0, $h0)
        if ($headText -match "(?im)^Transfer-Encoding:\s*chunked") { $chunked = $true }
        $m0 = [regex]::Match($headText, "(?im)^Content-Length:\s*(\d+)")
        if ($m0.Success) { $contentLength = [int]$m0.Groups[1].Value } else { $contentLength = 0 }
      }
      $bodyLen0 = $all0.Length - ($h0 + 4)
      if ($chunked) {
        if ($text0.Substring($h0 + 4) -match "0`r`n`r`n$") { $complete = $true }
      }
      else {
        if ($bodyLen0 -ge $contentLength) { $complete = $true }
      }
    }

    if ($idle) { Log-Line ("idle connection from " + $remote + " closed (no bytes)"); $client.Close(); continue }
    if ($closedEarly -and -not $complete) {
      Log-Line ("client closed after " + $ms.Length + " bytes (incomplete)")
      $client.Close(); continue
    }
    if (-not $complete -and -not $tooBig) {
      Log-Line ("timeout waiting for body: got " + $ms.Length + " bytes, expected headers+" + $contentLength)
      $client.Close(); continue
    }
    if ($tooBig) {
      Log-Line "ERROR body too large"
      Write-HttpResponse $stream 413 "Payload Too Large" '{"ok":false,"error":"body too large"}'
      $client.Close(); continue
    }

    $all = $ms.ToArray()
    $text = [System.Text.Encoding]::ASCII.GetString($all)
    $headerEnd = $text.IndexOf("`r`n`r`n")
    if ($headerEnd -lt 0) {
      Log-Line "ERROR incomplete request"
      Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"incomplete request"}'
      $client.Close(); continue
    }

    $head = $text.Substring(0, $headerEnd)
    $firstLine = ($head -split "`r`n")[0]
    Log-Line ("REQ from " + $remote + ": " + $firstLine + " | bytes=" + $all.Length)
    $parts = $firstLine -split " "
    $method = [string]$parts[0]
    $path = ""
    if ($parts.Length -gt 1) { $path = [string]$parts[1] }
    $bodyStart = $headerEnd + 4
    $bodyLen = [Math]::Max(0, $all.Length - $bodyStart)
    $bodyText = ""
    if ($chunked) {
      $rawChunked = [System.Text.Encoding]::ASCII.GetString($all, $bodyStart, $bodyLen)
      $decoded = Decode-Chunked $rawChunked
      $bodyText = [System.Text.Encoding]::ASCII.GetString($decoded)
      Log-Line ("chunked body decoded: " + $bodyText.Length + " chars")
    }
    elseif ($bodyLen -gt 0) {
      $bodyText = [System.Text.Encoding]::UTF8.GetString($all, $bodyStart, $bodyLen)
    }

    if ($method -eq "OPTIONS") {
      Log-Line ("OPTIONS " + $path + " -> 204")
      Write-HttpResponse $stream 204 "No Content" ""
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/ping")) {
      $pingIp = First-PrinterIp
      $json = '{"ok":true,"queue":"' + $Queue + '","resolved":"' + $script:ResolvedQueue + '","printerIp":"' + $pingIp + '","tcp":"' + $TcpIp + ':' + $TcpPort + '","runtime":"powershell"}'
      Log-Line ("GET " + $path + " -> 200")
      Write-HttpResponse $stream 200 "OK" $json
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/test")) {
      try {
        $testIp = First-PrinterIp
        $reach = ""
        if ($testIp -ne "") { $reach = Test-Tcp $testIp 9100 }
        if ($reach -ne "") {
          Log-Line ("TEST refused: " + $testIp + ":9100 unreachable - " + $reach)
          $msg = "PRINT FAILED - nothing was sent to the printer.`r`n`r`nPrinter address: " + $testIp + ":9100`r`nReason: " + $reach + "`r`n`r`nOpen http://127.0.0.1:9111/diag for the full picture."
          Write-TextResponse $stream 200 "OK" $msg
        }
        else {
          $testBytes = New-TestReceipt
          if ($testIp -ne "") { $testErr = Send-ToTcp $testIp 9100 $testBytes }
          else { $testErr = Send-Receipt $testBytes }
          if ($testErr -eq "") {
            $where = "queue " + $script:ResolvedQueue
            if ($testIp -ne "") { $where = $testIp + ":9100 (network)" }
            Log-Line ("TEST -> printed " + $testBytes.Length + " bytes to " + $where)
            Write-TextResponse $stream 200 "OK" ("OK - printed " + $testBytes.Length + " bytes to " + $where)
          }
          else {
            Log-Line ("TEST FAILED: " + $testErr)
            Write-TextResponse $stream 200 "OK" ("PRINT FAILED`r`n`r`nReason: " + $testErr + "`r`n`r`nOpen http://127.0.0.1:9111/diag for the full picture.")
          }
        }
      }
      catch {
        Log-Line ("TEST EXCEPTION: " + $_.Exception.Message)
        Write-TextResponse $stream 200 "OK" ("TEST ERROR`r`n`r`n" + $_.Exception.Message)
      }
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/diag")) {
      $sb = New-Object System.Text.StringBuilder
      [void]$sb.AppendLine("QESHTA BRIDGE DIAG")
      [void]$sb.AppendLine("time: " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"))
      [void]$sb.AppendLine("bridge: running on port " + $Port)
      [void]$sb.AppendLine("queue: configured '" + $Queue + "' resolved '" + $script:ResolvedQueue + "'")
      if ($script:Cfg) { [void]$sb.AppendLine("config: OK - poll " + $script:PollSeconds + "s") }
      else { [void]$sb.AppendLine("config: MISSING bridge.config.json next to bridge.ps1") }
      [void]$sb.AppendLine("")
      [void]$sb.AppendLine("PC network addresses:")
      $local = Get-LocalIpInfo
      if ($local.Count -eq 0) { [void]$sb.AppendLine("  (could not read any IPv4 address)") }
      foreach ($l in $local) {
        [void]$sb.AppendLine("  " + $l.Ip + "  mask " + $l.Mask + "  [" + $l.Nic + "]")
      }
      [void]$sb.AppendLine("")
      $printerIps = @()
      if ($null -ne $script:BranchIp) {
        foreach ($k in @($script:BranchIp.Keys)) {
          $v = [string]$script:BranchIp[$k]
          if ($v -ne "") { $printerIps += $v }
        }
      }
      $awakeTxt = "yes"
      if (-not $script:PrinterAwake) { $awakeTxt = "NO - the printer is not answering on 9100" }
      [void]$sb.AppendLine("printer awake: " + $awakeTxt)
      [void]$sb.AppendLine("")
      [void]$sb.AppendLine("windows queues:")
      $qlist = Get-PrinterList
      if ($qlist.Count -eq 0) { [void]$sb.AppendLine("  (could not read the printer list)") }
      foreach ($q in $qlist) {
        $qs = ""
        try { $qs = [string]$q.Status } catch { $qs = "" }
        if ($qs -eq "") { $qs = "unknown" }
        [void]$sb.AppendLine("  " + $q.Name + "  [" + $qs + "]  driver: " + $q.Driver)
      }
      [void]$sb.AppendLine("")
      if ($printerIps.Count -eq 0) {
        [void]$sb.AppendLine("printer: no network address configured - the bridge uses the Windows queue")
      }
      foreach ($pip in $printerIps) {
        [void]$sb.AppendLine("printer address: " + $pip + ":9100")
        $sameList = @()
        foreach ($l in $local) {
          if ($l.Mask -eq "") { continue }
          $same = "unknown"
          try {
            $a = (Ip-ToUInt $l.Ip) -band (Ip-ToUInt $l.Mask)
            $b = (Ip-ToUInt $pip) -band (Ip-ToUInt $l.Mask)
            if ($a -eq $b) { $same = "YES" } else { $same = "no" }
          } catch { $same = "unknown" }
          $sameList += ($l.Ip + " -> same subnet: " + $same)
        }
        foreach ($t in $sameList) { [void]$sb.AppendLine("  " + $t) }
        $ce = Test-Tcp $pip 9100
        if ($ce -eq "") { [void]$sb.AppendLine("tcp test: OK - the printer answered on port 9100") }
        else { [void]$sb.AppendLine("tcp test: FAILED - " + $ce) }
        [void]$sb.AppendLine("")
      }
      [void]$sb.AppendLine("last log lines:")
      try {
        $tail = @(Get-Content -Path $LogFile -Tail 12 -ErrorAction Stop)
        foreach ($t in $tail) { [void]$sb.AppendLine("  " + $t) }
      } catch { [void]$sb.AppendLine("  (no log file yet)") }
      Write-TextResponse $stream 200 "OK" $sb.ToString()
    }
    elseif ($method -eq "POST" -and $path.StartsWith("/print")) {
      $dataMatch = [regex]::Match($bodyText, '"data"\s*:\s*"([A-Za-z0-9+/=\s]+)"')
      if (-not $dataMatch.Success -and $bodyText -match "(?:^|&)data=([^&]+)") {
        $formData = [System.Uri]::UnescapeDataString($Matches[1])
        Log-Line ("form body: data " + $formData.Length + " chars")
        $dataMatch = [regex]::Match($formData, "^([A-Za-z0-9+/=\s]+)$")
      }
      if (-not $dataMatch.Success) {
        Log-Line ("POST " + $path + " bytes=" + $bodyLen + " -> 400 no data field")
        Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"no data field in body"}'
      }
      else {
        $queueName = $Queue
        $qm = [regex]::Match($bodyText, '"queue"\s*:\s*"([^"]*)"')
        if ($qm.Success -and $qm.Groups[1].Value) { $queueName = $qm.Groups[1].Value }
        elseif ($bodyText -match "(?:^|&)queue=([^&]+)") { $queueName = [System.Uri]::UnescapeDataString($Matches[1]) }
        $ip = $TcpIp
        $im = [regex]::Match($bodyText, '"ip"\s*:\s*"([^"]*)"')
        if ($im.Success -and $im.Groups[1].Value) { $ip = $im.Groups[1].Value }
        $pnum = $TcpPort
        $pm = [regex]::Match($bodyText, '"port"\s*:\s*(\d+)')
        if ($pm.Success) { $pnum = [int]$pm.Groups[1].Value }

        $b64 = $dataMatch.Groups[1].Value -replace "\s", ""
        $data = $null
        try { $data = [Convert]::FromBase64String($b64) } catch { $data = $null }
        if ($data -eq $null -or $data.Length -eq 0) {
          Log-Line ("POST " + $path + " bytes=" + $bodyLen + " -> 400 bad base64")
          Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"bad base64 data"}'
        }
        else {
          $script:ResolvedQueue = $queueName
          $queueError = Send-Receipt $data
          if ($queueError -eq "") {
            Log-Line ("POST " + $path + " bytes=" + $data.Length + " -> 200 queue " + $queueName)
            $json = '{"ok":true,"via":"queue","queue":"' + $queueName + '","bytes":' + $data.Length + '}'
            Write-HttpResponse $stream 200 "OK" $json
          }
          else {
            Log-Line ("POST queue failed: " + $queueError)
            $tcpError = "skipped"
            if ($ip) { $tcpError = Send-ToTcp $ip $pnum $data }
            if ($tcpError -eq "") {
              Log-Line ("POST " + $path + " -> 200 tcp " + $ip + ":" + $pnum)
              $json = '{"ok":true,"via":"tcp","bytes":' + $data.Length + '}'
              Write-HttpResponse $stream 200 "OK" $json
            }
            else {
              $safe = ($queueError + " | tcp: " + $tcpError) -replace '[\\"]', "'"
              Log-Line ("POST " + $path + " -> 502 " + $safe)
              $json = '{"ok":false,"error":"' + $safe + '","tried":"queue+tcp"}'
              Write-HttpResponse $stream 502 "Bad Gateway" $json
            }
          }
        }
      }
    }
    else {
      Log-Line ("UNKNOWN " + $method + " " + $path + " -> 404")
      Write-HttpResponse $stream 404 "Not Found" '{"ok":false,"error":"not found"}'
    }
  }
  catch {
    $msg = [string]$_.Exception.Message
    $now = Get-Date
    if ($msg -eq $script:LastErr) { $script:ErrRepeat = $script:ErrRepeat + 1 }
    else { $script:LastErr = $msg; $script:ErrRepeat = 1 }
    $age = 999
    try { $age = ($now - $script:LastErrAt).TotalSeconds } catch { $age = 999 }
    if ($script:ErrRepeat -eq 1 -or $age -ge 60 -or ($script:ErrRepeat % 60) -eq 0) {
      Log-Line ("EXCEPTION " + $msg + " (repeated " + $script:ErrRepeat + "x)")
      $script:LastErrAt = $now
    }
    Start-Sleep -Milliseconds 500
  }
  finally {
    if ($client -ne $null) { try { $client.Close() } catch {} }
  }
}
