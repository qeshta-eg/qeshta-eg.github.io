Qeshta print bridge - how to run it on the shop PC
==================================================

Prints the cashier receipt with no dialog: the page talks to this small
program on http://127.0.0.1:9111, and it pushes the receipt to the Windows
printer queue (XP-80, USB) as raw ESC/POS. If the queue is not reachable it
tries the network printer on port 9100, and if that fails too the cashier
falls back to the normal Chrome print window.

Setup (once):
1) Install Node.js LTS from https://nodejs.org  (next, next, finish)
2) Put this whole folder on the PC, e.g. C:\qeshta-print-bridge
   Files needed: print-bridge.js, rawprint.ps1, start-bridge.bat
3) Double-click start-bridge.bat and leave the black window open all day.
4) Check: open http://127.0.0.1:9111/ping in Chrome. It should show
   {"ok":true,"queue":"XP-80", ...}

Changing the queue name (if the printer is not called XP-80):
  set QESHTA_QUEUE=MyPrinter && node print-bridge.js
Changing the network fallback printer:
  set QESHTA_PRINTER=192.168.1.150 && node print-bridge.js

Notes:
- The Windows queue must exist and print a Windows test page first.
- The receipt is a raster image sent as ESC/POS, so the queue must accept RAW
  data (the Generic / Text Only driver does).
