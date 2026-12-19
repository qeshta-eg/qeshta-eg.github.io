# Qeshta POS - print bridge (PowerShell only, no Node needed)
# Listens on http://127.0.0.1:9111/ and prints receipts two ways:
#   1) Windows print queue (USB): raw ESC/POS through winspool WritePrinter
#   2) Network printer: raw ESC/POS over TCP port 9100
# Start with start-bridge.bat. Keep the window open.

param(
  [int]$Port = 9111,
  [string]$Queue = "XP-80",
  [string]$TcpIp = "192.168.1.150",
  [int]$TcpPort = 9100
)

$ErrorActionPreference = "Stop"

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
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
  public static bool Send(string printer, byte[] bytes) {
    IntPtr h;
    if (!OpenPrinter(printer, out h, IntPtr.Zero)) return false;
    DOCINFOA di = new DOCINFOA();
    di.pDocName = "Qeshta Receipt";
    di.pDataType = "RAW";
    bool ok = StartDocPrinter(h, 1, di);
    if (ok) {
      StartPagePrinter(h);
      IntPtr p = Marshal.AllocCoTaskMem(bytes.Length);
      Marshal.Copy(bytes, 0, p, bytes.Length);
      int written;
      ok = WritePrinter(h, p, bytes.Length, out written);
      Marshal.FreeCoTaskMem(p);
      EndPagePrinter(h);
      EndDocPrinter(h);
    }
    ClosePrinter(h);
    return ok;
  }
}
"@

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
          "Connection: close`r`n`r`n"
  $hb = [System.Text.Encoding]::ASCII.GetBytes($head)
  $Stream.Write($hb, 0, $hb.Length)
  if ($body.Length -gt 0) { $Stream.Write($body, 0, $body.Length) }
  $Stream.Flush()
}

function Send-ToQueue {
  param([string]$QueueName, [byte[]]$Bytes)
  try { return [QeshtaRaw]::Send($QueueName, $Bytes) } catch { return $false }
}

function Send-ToTcp {
  param([string]$Ip, [int]$TcpPortNumber, [byte[]]$Bytes)
  $client = $null
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $iar = $client.BeginConnect($Ip, $TcpPortNumber, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne(3000)) { $client.Close(); return $false }
    $client.EndConnect($iar)
    $stream = $client.GetStream()
    $stream.Write($Bytes, 0, $Bytes.Length)
    $stream.Flush()
    Start-Sleep -Milliseconds 200
    $stream.Close()
    $client.Close()
    return $true
  } catch {
    if ($client -ne $null) { try { $client.Close() } catch {} }
    return $false
  }
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Host ""
Write-Host "Bridge running on 9111 - keep this window open" -ForegroundColor Green
Write-Host ("Windows queue: " + $Queue)
Write-Host ("Network fallback: " + $TcpIp + ":" + $TcpPort)
Write-Host ""

while ($true) {
  $client = $null
  try {
    $client = $listener.AcceptTcpClient()
    $client.ReceiveTimeout = 5000
    $stream = $client.GetStream()
    $buf = New-Object byte[] 32768
    $ms = New-Object System.IO.MemoryStream
    $contentLength = 0
    $deadline = (Get-Date).AddSeconds(10)

    while ((Get-Date) -lt $deadline) {
      if ($stream.DataAvailable) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -gt 0) { $ms.Write($buf, 0, $n) }
      }
      $have = [int]$ms.Length
      $all0 = $ms.ToArray()
      $text = [System.Text.Encoding]::ASCII.GetString($all0)
      $idx = $text.IndexOf("`r`n`r`n")
      if ($idx -ge 0) {
        if ($contentLength -eq 0) {
          $m = [regex]::Match($text.Substring(0, $idx), "(?im)^Content-Length:\s*(\d+)")
          if ($m.Success) { $contentLength = [int]$m.Groups[1].Value }
        }
        if (($have - ($idx + 4)) -ge $contentLength) { break }
      }
      Start-Sleep -Milliseconds 10
    }

    $all = $ms.ToArray()
    $text = [System.Text.Encoding]::ASCII.GetString($all)
    $headerEnd = $text.IndexOf("`r`n`r`n")
    if ($headerEnd -lt 0) { Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"bad request"}'; $client.Close(); continue }

    $head = $text.Substring(0, $headerEnd)
    $firstLine = ($head -split "`r`n")[0]
    $parts = $firstLine -split " "
    $method = $parts[0]
    $path = ""
    if ($parts.Length -gt 1) { $path = [string]$parts[1] }
    $bodyStart = $headerEnd + 4
    $bodyText = ""
    if (($all.Length - $bodyStart) -gt 0 -and $contentLength -gt 0) {
      $take = [Math]::Min($contentLength, $all.Length - $bodyStart)
      $bodyText = [System.Text.Encoding]::UTF8.GetString($all, $bodyStart, $take)
    }

    if ($method -eq "OPTIONS") {
      Write-HttpResponse $stream 200 "OK" '{"ok":true}'
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/ping")) {
      $json = '{"ok":true,"queue":"' + $Queue + '","tcp":"' + $TcpIp + ':' + $TcpPort + '","runtime":"powershell"}'
      Write-HttpResponse $stream 200 "OK" $json
    }
    elseif ($method -eq "POST" -and $path.StartsWith("/print")) {
      $obj = $null
      try { $obj = $bodyText | ConvertFrom-Json } catch { $obj = $null }
      if ($obj -eq $null -or -not $obj.data) {
        Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"empty payload"}'
      }
      else {
        $queueName = $Queue
        if ($obj.queue) { $queueName = [string]$obj.queue }
        $ip = $TcpIp
        if ($obj.ip) { $ip = [string]$obj.ip }
        $pnum = $TcpPort
        if ($obj.port) { $pnum = [int]$obj.port }
        $data = [Convert]::FromBase64String([string]$obj.data)
        if ($data.Length -eq 0) {
          Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"empty payload"}'
        }
        else {
          $okQueue = Send-ToQueue $queueName $data
          if ($okQueue) {
            $json = '{"ok":true,"via":"queue","queue":"' + $queueName + '","bytes":' + $data.Length + '}'
            Write-HttpResponse $stream 200 "OK" $json
          }
          else {
            $okTcp = $false
            if ($ip) { $okTcp = Send-ToTcp $ip $pnum $data }
            if ($okTcp) {
              $json = '{"ok":true,"via":"tcp","bytes":' + $data.Length + '}'
              Write-HttpResponse $stream 200 "OK" $json
            }
            else {
              $json = '{"ok":false,"error":"queue: could not print to ' + $queueName + ' | tcp: ' + $ip + ':' + $pnum + ' unreachable","tried":"queue+tcp"}'
              Write-HttpResponse $stream 502 "Bad Gateway" $json
            }
          }
        }
      }
    }
    else {
      Write-HttpResponse $stream 404 "Not Found" '{"ok":false,"error":"not found"}'
    }
  }
  catch {
    try { Write-Host ("error: " + $_.Exception.Message) -ForegroundColor Red } catch {}
  }
  finally {
    if ($client -ne $null) { try { $client.Close() } catch {} }
  }
}
