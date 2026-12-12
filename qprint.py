#!/usr/bin/env python3
# Qeshta print bridge for Epson TM printers (ESC/POS over raw TCP 9100).
# Polls Supabase for print jobs, prints them, and writes the result back.
import argparse, base64, json, os, socket, ssl, subprocess, sys, time
import urllib.request

DEFAULT_API = "https://ndcgsiafpgpzilpvtvbi.supabase.co"
DEFAULT_KEY = "sb_publishable_8ye8GRgK9sMKGNZLlX0lsA_k2qHsvjO"
DEFAULT_IP  = "192.168.1.102"

def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)

def rpc(api, key, name, payload, timeout=25):
    body = json.dumps(payload).encode()
    req = urllib.request.Request(api.rstrip("/") + "/rest/v1/rpc/" + name, data=body, method="POST")
    req.add_header("apikey", key)
    req.add_header("Authorization", "Bearer " + key)
    req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout, context=ssl.create_default_context()) as r:
        raw = r.read()
    return json.loads(raw) if raw.strip() else None

def escpos(width, height, raw, drawer, chunk=256):
    bw = (width + 7) // 8
    out = bytearray(b"\x1b@")
    y = 0
    while y < height:
        rows = min(chunk, height - y)
        out += b"\x1d\x76\x30\x00"
        out += bytes([bw & 0xFF, (bw >> 8) & 0xFF, rows & 0xFF, (rows >> 8) & 0xFF])
        out += raw[y * bw:(y + rows) * bw]
        y += rows
    out += b"\x1b\x64\x03"
    if drawer:
        out += b"\x1b\x70\x00\x19\xfa"
    out += b"\x1d\x56\x42\x00"
    return bytes(out)

def send(ip, payload, port, timeout=10):
    with socket.create_connection((ip, port), timeout=timeout) as s:
        s.settimeout(timeout)
        s.sendall(payload)

BOOT_SCRIPT = """#!/data/data/com.termux/files/usr/bin/bash
termux-wake-lock 2>/dev/null
while true; do
  python "$HOME/.qprint/qprint.py" --token "$(cat "$HOME/.qprint/token")" >> "$HOME/.qprint/log.txt" 2>&1
  sleep 5
done
"""

def is_termux():
    p = os.environ.get("PREFIX", "")
    return "com.termux" in p or "com.termux" in sys.executable

def do_install(token):
    home = os.path.expanduser("~")
    d = os.path.join(home, ".qprint")
    os.makedirs(d, exist_ok=True)
    me = os.path.abspath(__file__)
    dst = os.path.join(d, "qprint.py")
    if os.path.abspath(dst) != me:
        with open(me, "rb") as f, open(dst, "wb") as g:
            g.write(f.read())
    tf = os.path.join(d, "token")
    with open(tf, "w") as f:
        f.write(token.strip() + "\n")
    try:
        os.chmod(tf, 0o600)
    except Exception:
        pass
    log("installed: " + dst)
    log("token saved: " + tf)
    if is_termux():
        boot_dir = os.path.join(home, ".termux", "boot")
        os.makedirs(boot_dir, exist_ok=True)
        boot = os.path.join(boot_dir, "qprint.sh")
        with open(boot, "w") as f:
            f.write(BOOT_SCRIPT)
        os.chmod(boot, 0o755)
        log("boot script: " + boot)
        subprocess.Popen(["bash", boot], start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        logf = open(os.path.join(d, "log.txt"), "ab")
        subprocess.Popen([sys.executable, dst, "--token", token.strip()],
                         start_new_session=True, stdout=logf, stderr=subprocess.STDOUT)
        print("NOTE: no Termux here, so no boot script was written.")
        print("Keep this program running in its own window, or add it to your OS startup apps.")
    time.sleep(3)
    logf = os.path.join(d, "log.txt")
    if os.path.exists(logf):
        with open(logf) as f:
            tail = "".join(f.readlines()[-6:])
        print(tail)
    print("DONE: print bridge installed and running.")

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--token")
    ap.add_argument("--install", metavar="TOKEN", help="one-time setup on the Android device")
    ap.add_argument("--api", default=DEFAULT_API)
    ap.add_argument("--key", default=DEFAULT_KEY)
    ap.add_argument("--ip", default=None, help="override printer IP (default: branch setting from the database)")
    ap.add_argument("--port", type=int, default=9100)
    ap.add_argument("--poll", type=float, default=2.0)
    ap.add_argument("--once", action="store_true")
    a = ap.parse_args()
    if a.install:
        do_install(a.install)
        return
    if not a.token:
        ap.error("--token is required (or use --install TOKEN)")

    try:
        subprocess.run(["termux-wake-lock"], timeout=5, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        log("wake lock: on")
    except Exception:
        pass

    log("bridge started (printer %s:%d, poll %.1fs)" % (a.ip or "from branch setting", a.port, a.poll))
    errs = 0
    while True:
        try:
            jobs = rpc(a.api, a.key, "bridge_claim", {"p_token": a.token, "p_max": 5}) or []
            if errs:
                log("connection to server back to normal")
            errs = 0
        except Exception as e:
            errs += 1
            log("cannot reach server: %s" % e)
            time.sleep(min(30.0, max(a.poll, a.poll * errs)))
            continue

        for j in jobs:
            jid = j.get("id")
            ip = a.ip or j.get("printer_ip") or DEFAULT_IP
            w = int(j.get("width") or 576)
            h = int(j.get("height") or 0)
            try:
                raw = base64.b64decode(j.get("raster_b64") or "")
                bw = (w + 7) // 8
                if h <= 0 or len(raw) < bw * h:
                    raise ValueError("receipt image incomplete (%d bytes for %dx%d)" % (len(raw), w, h))
                payload = escpos(w, h, raw, bool(j.get("drawer")))
                t0 = time.time()
                send(ip, payload, a.port)
                ms = int((time.time() - t0) * 1000)
                log("printed job %s on %s (%d bytes, %d ms)" % (jid, ip, len(payload), ms))
                rpc(a.api, a.key, "bridge_result", {"p_token": a.token, "p_job_id": jid, "p_ok": True})
            except Exception as e:
                msg = str(e)[:300] or e.__class__.__name__
                log("job %s FAILED: %s" % (jid, msg))
                try:
                    rpc(a.api, a.key, "bridge_result", {"p_token": a.token, "p_job_id": jid, "p_ok": False, "p_error": msg})
                except Exception as e2:
                    log("could not report failure: %s" % e2)

        if a.once:
            break
        time.sleep(a.poll)

if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
