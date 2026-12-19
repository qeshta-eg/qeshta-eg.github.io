/* Qeshta POS - local print bridge
   Listens on 127.0.0.1:9111 and prints receipts two ways:
   1) Windows print queue (USB): writes raw ESC/POS through winspool via rawprint.ps1
   2) Network printer: raw ESC/POS over TCP port 9100
   No npm dependencies. Start with: node print-bridge.js
*/
const http = require('http');
const net = require('net');
const os = require('os');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const PORT = 9111;
const QUEUE = process.env.QESHTA_QUEUE || 'XP-80';
const TCP_IP = process.env.QESHTA_PRINTER || '';
const TCP_PORT = Number(process.env.QESHTA_PORT || 9100);
const PS1 = path.join(__dirname, 'rawprint.ps1');

function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET,POST,OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  res.setHeader('Access-Control-Allow-Private-Network', 'true');
}
function sendJson(res, code, obj) {
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(obj));
}
function tcpSend(ip, port, buf, cb) {
  const sock = net.connect({ host: ip, port: port });
  let done = false;
  const fin = (err) => { if (done) return; done = true; try { sock.destroy(); } catch (e) {} cb(err); };
  sock.setTimeout(5000);
  sock.on('connect', () => sock.write(buf, () => sock.end()));
  sock.on('timeout', () => fin(new Error('timeout talking to printer')));
  sock.on('error', (e) => fin(e));
  sock.on('close', () => fin(null));
}
function queueSend(queue, buf, cb) {
  if (os.platform() !== 'win32') return cb(new Error('windows queue only on win32'));
  if (!fs.existsSync(PS1)) return cb(new Error('rawprint.ps1 missing next to print-bridge.js'));
  const tmp = path.join(os.tmpdir(), 'qeshta-' + Date.now() + '.bin');
  try { fs.writeFileSync(tmp, buf); } catch (e) { return cb(e); }
  const ps = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', PS1, '-Printer', queue, '-File', tmp]);
  let out = '', err = '';
  ps.stdout.on('data', (d) => { out += d; });
  ps.stderr.on('data', (d) => { err += d; });
  ps.on('error', (e) => { try { fs.unlinkSync(tmp); } catch (x) {} cb(e); });
  ps.on('close', (code) => {
    try { fs.unlinkSync(tmp); } catch (x) {}
    if (code === 0 && out.indexOf('OK') > -1) return cb(null);
    cb(new Error((err || out || 'powershell failed').trim().slice(0, 300)));
  });
}

const server = http.createServer((req, res) => {
  cors(res);
  if (req.method === 'OPTIONS') { res.writeHead(204); return res.end(); }
  if (req.method === 'GET' && req.url.startsWith('/ping')) {
    return sendJson(res, 200, { ok: true, queue: QUEUE, tcp: TCP_IP ? TCP_IP + ':' + TCP_PORT : null, platform: os.platform() });
  }
  if (req.method === 'POST' && req.url.startsWith('/print')) {
    let body = '';
    req.on('data', (c) => { body += c; if (body.length > 8e6) req.destroy(); });
    req.on('end', () => {
      let p;
      try { p = JSON.parse(body || '{}'); } catch (e) { return sendJson(res, 400, { ok: false, error: 'bad json' }); }
      const buf = Buffer.from(String(p.data || ''), 'base64');
      if (!buf.length) return sendJson(res, 400, { ok: false, error: 'empty payload' });
      const queue = p.queue || QUEUE;
      const ip = p.ip || TCP_IP;
      const port = Number(p.port || TCP_PORT);
      const viaQueue = (errQ) => {
        if (!ip) return sendJson(res, 502, { ok: false, error: 'queue: ' + (errQ && errQ.message), tried: 'queue' });
        tcpSend(ip, port, buf, (errT) => {
          if (!errT) return sendJson(res, 200, { ok: true, via: 'tcp', bytes: buf.length });
          sendJson(res, 502, { ok: false, error: 'queue: ' + (errQ && errQ.message) + ' | tcp: ' + (errT && errT.message), tried: 'queue+tcp' });
        });
      };
      queueSend(queue, buf, (errQ) => {
        if (!errQ) return sendJson(res, 200, { ok: true, via: 'queue', queue: queue, bytes: buf.length });
        viaQueue(errQ);
      });
    });
    return;
  }
  sendJson(res, 404, { ok: false, error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('Qeshta print bridge ready on http://127.0.0.1:' + PORT);
  console.log('Windows queue: ' + QUEUE + (TCP_IP ? ' | network fallback: ' + TCP_IP + ':' + TCP_PORT : ''));
});
