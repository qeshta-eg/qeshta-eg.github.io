Qeshta print bridge - how to run it on the shop PC
==================================================

Prints the cashier receipt with no dialog. The page talks to a small local
program on http://127.0.0.1:9111 and that program pushes the receipt to the
Windows printer queue (XP-80, USB) as raw ESC/POS. If the queue fails it tries
the network printer on port 9100, and if that fails too the cashier falls back
to the Chrome print window.

NO INSTALL NEEDED. Windows PowerShell is already on the PC.

Auto-printing: the bridge also polls the backend every few seconds and prints
any new order for its branch by itself, so the cashier needs no dialog at all.
The settings live in bridge.config.json - do not edit it unless the branch
changes.

Setup (once):
1) Put all these files in one folder, for example C:\qeshta-print-bridge
2) Double-click start-bridge.bat
3) A window opens and stays open. It says:
     Bridge running on 9111 - keep this window open
   Leave it open while the shop is working.
4) Check: open http://127.0.0.1:9111/ping in Chrome. It should show
   {"ok":true,"queue":"XP-80", ...}

Files:
  bridge.ps1            the bridge itself (PowerShell)
  bridge.config.json    backend + branch settings (already filled in)
  start-bridge.bat      double-click this
  print-bridge.js       same bridge for PCs that have Node.js installed
  start-bridge-node.bat runs the Node version instead
  rawprint.ps1          standalone raw-print helper (used by the Node version)

Changing the printer queue name (if it is not called XP-80):
  powershell -NoProfile -ExecutionPolicy Bypass -File bridge.ps1 -Queue "MyPrinter"
Changing the network fallback:
  powershell -NoProfile -ExecutionPolicy Bypass -File bridge.ps1 -TcpIp 192.168.1.150

Notes:
- The Windows queue must exist and print a Windows test page first.
- Receipts are sent as a raster image (ESC/POS GS v 0), so Arabic prints
  exactly as designed. The queue must accept RAW data.

Troubleshooting - "StartDocPrinter failed: 1905 The specified printer has been deleted"
------------------------------------------------------------------------------
1905 means Windows itself refused the queue, not that the bridge lost the name.
It happened for real on 24/12/2026 and the fix was:
  1) Restart the Windows Print Spooler:
       services.msc  ->  Print Spooler  ->  Restart
     (or: powershell -Command "Restart-Service Spooler")
  2) Print a Windows test page on the queue. If it comes out, the queue is fine.
  3) Run start-bridge.bat again.
If the test page does NOT come out, the problem is the printer or its port:
  - check the printer's own IP on its self-test page (it must still be 192.168.1.151)
  - ping that IP from the shop PC
  - make sure the printer port is Standard TCP/IP -> 192.168.1.151 -> RAW 9100
    (an LPT1 port leaves the queue showing "Error" and nothing prints)

The bridge retries a failed job 3 times, 20 seconds apart, before it reports it
as failed. When a queue is in Error the bridge skips it and goes straight to the
network address instead of waiting for the queue to fail.

Full picture on the shop PC: http://127.0.0.1:9111/diag
It shows every Windows queue with its state, the TCP test and the last log lines.
