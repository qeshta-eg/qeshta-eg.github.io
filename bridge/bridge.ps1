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

Add-Type -TypeDefinition @"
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

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Log-Line ("BRIDGE STARTED on port " + $Port + " | queue=" + $Queue + " | tcp=" + $TcpIp + ":" + $TcpPort)

while ($true) {
  $client = $null
  try {
    $client = $listener.AcceptTcpClient()
    $client.ReceiveTimeout = 20000
    $stream = $client.GetStream()
    $buf = New-Object byte[] 65536
    $ms = New-Object System.IO.MemoryStream
    $contentLength = -1
    $headerDone = $false
    $deadline = (Get-Date).AddSeconds(20)
    $tooBig = $false

    while ((Get-Date) -lt $deadline) {
      if ($stream.DataAvailable) {
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        $ms.Write($buf, 0, $n)
      }
      if ($ms.Length -gt $MaxBody) { $tooBig = $true; break }
      $all0 = $ms.ToArray()
      $text0 = [System.Text.Encoding]::ASCII.GetString($all0)
      if (-not $headerDone) {
        $h0 = $text0.IndexOf("`r`n`r`n")
        if ($h0 -ge 0) {
          $headerDone = $true
          $m0 = [regex]::Match($text0.Substring(0, $h0), "(?im)^Content-Length:\s*(\d+)")
          if ($m0.Success) { $contentLength = [int]$m0.Groups[1].Value } else { $contentLength = 0 }
        }
      }
      if ($headerDone) {
        $h0 = $text0.IndexOf("`r`n`r`n")
        if (($all0.Length - ($h0 + 4)) -ge $contentLength) { break }
      }
      Start-Sleep -Milliseconds 10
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
    $parts = $firstLine -split " "
    $method = [string]$parts[0]
    $path = ""
    if ($parts.Length -gt 1) { $path = [string]$parts[1] }
    $bodyStart = $headerEnd + 4
    $bodyLen = [Math]::Max(0, $all.Length - $bodyStart)
    $bodyText = ""
    if ($bodyLen -gt 0) { $bodyText = [System.Text.Encoding]::UTF8.GetString($all, $bodyStart, $bodyLen) }

    if ($method -eq "OPTIONS") {
      Log-Line ("OPTIONS " + $path + " -> 204")
      Write-HttpResponse $stream 204 "No Content" ""
    }
    elseif ($method -eq "GET" -and $path.StartsWith("/ping")) {
      $json = '{"ok":true,"queue":"' + $Queue + '","tcp":"' + $TcpIp + ':' + $TcpPort + '","runtime":"powershell"}'
      Log-Line ("GET " + $path + " -> 200")
      Write-HttpResponse $stream 200 "OK" $json
    }
    elseif ($method -eq "POST" -and $path.StartsWith("/print")) {
      $dataMatch = [regex]::Match($bodyText, '"data"\s*:\s*"([A-Za-z0-9+/=\s]+)"')
      if (-not $dataMatch.Success) {
        Log-Line ("POST " + $path + " bytes=" + $bodyLen + " -> 400 no data field")
        Write-HttpResponse $stream 400 "Bad Request" '{"ok":false,"error":"no data field in body"}'
      }
      else {
        $queueName = $Queue
        $qm = [regex]::Match($bodyText, '"queue"\s*:\s*"([^"]*)"')
        if ($qm.Success -and $qm.Groups[1].Value) { $queueName = $qm.Groups[1].Value }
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
          $queueError = [QeshtaRaw]::Send($queueName, $data)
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
