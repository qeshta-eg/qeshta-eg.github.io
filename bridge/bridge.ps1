# Qeshta POS - print bridge (PowerShell only, no Node needed)
# Listens on http://127.0.0.1:9111/ and prints receipts two ways:
#   1) Windows print queue (USB): raw ESC/POS through winspool WritePrinter
#   2) Network printer: raw ESC/POS over TCP port 9100
# Logs every request to bridge.log next to this script.

param(
  [int]$Port = 9111,
  [string]$Queue = "XP-80",
  [string]$TcpIp = "192.168.1.150",
  [int]$TcpPort = 9100
)

$ErrorActionPreference = "Stop"
$LogFile = Join-Path $PSScriptRoot "bridge.log"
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
    ms.Write(new byte[]{0x0A,0x0A,0x0A,0x0A,0x1D,0x56,0x42,0x00}, 0, 8);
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

function Send-ToTcp {
  param([string]$Ip, [int]$TcpPortNumber, [byte[]]$Bytes)
  $client = $null
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $iar = $client.BeginConnect($Ip, $TcpPortNumber, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne(2500)) { $client.Close(); return "connect timeout" }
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
    $list = @(Get-Printer -ErrorAction Stop | ForEach-Object { New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName } })
  }
  catch {
    try {
      $list = @(Get-WmiObject -Class Win32_Printer -ErrorAction Stop | ForEach-Object { New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName } })
    }
    catch {
      try {
        $list = @(Get-CimInstance -ClassName Win32_Printer -ErrorAction Stop | ForEach-Object { New-Object psobject -Property @{ Name = [string]$_.Name; Driver = [string]$_.DriverName } })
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
    $hits = @($list | Where-Object { (Normalize-QueueName $_.Name).Contains($norm) -or $norm.Contains((Normalize-QueueName $_.Name)) })
  }
  if ($hits.Count -eq 0) {
    Log-Line ("no printer matched '" + $Want + "' - keeping configured name")
    return $Want
  }
  $choice = $hits[0]
  if ($hits.Count -gt 1) {
    $generic = @($hits | Where-Object { ([string]$_.Driver) -match "Generic" -and ([string]$_.Driver) -match "Text" })
    if ($generic.Count -gt 0) { $choice = $generic[0] }
  }
  Log-Line ("resolved queue '" + $Want + "' -> '" + $choice.Name + "' (driver '" + $choice.Driver + "', matches=" + $hits.Count + ")")
  return [string]$choice.Name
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

while ($true) {
  $client = $null
  try {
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
      $json = '{"ok":true,"queue":"' + $Queue + '","resolved":"' + $script:ResolvedQueue + '","tcp":"' + $TcpIp + ':' + $TcpPort + '","runtime":"powershell"}'
      Log-Line ("GET " + $path + " -> 200")
      Write-HttpResponse $stream 200 "OK" $json
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/test")) {
      try {
        $testBytes = New-TestReceipt
        $testErr = Send-Receipt $testBytes
        if ($testErr -eq "") {
          Log-Line ("TEST -> printed " + $testBytes.Length + " bytes to " + $script:ResolvedQueue)
          Write-HttpResponse $stream 200 "OK" ('{"ok":true,"test":true,"bytes":' + $testBytes.Length + '}')
        }
        else {
          Log-Line ("TEST FAILED: " + $testErr)
          $safeT = $testErr -replace '[\\"]', "'"
          Write-HttpResponse $stream 502 "Bad Gateway" ('{"ok":false,"error":"' + $safeT + '"}')
        }
      }
      catch {
        Log-Line ("TEST EXCEPTION: " + $_.Exception.Message)
        Write-HttpResponse $stream 500 "Error" '{"ok":false,"error":"test failed"}'
      }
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
    Log-Line ("EXCEPTION " + $_.Exception.Message)
  }
  finally {
    if ($client -ne $null) { try { $client.Close() } catch {} }
  }
}
