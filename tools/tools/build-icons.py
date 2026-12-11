"""Qeshta launch-surface build.

1. Build the PWA icons from logo.webp with breathing room: the logo is a teal
   disc that fills its frame edge to edge, so a launcher or splash mask cuts the
   crown at the top and the smile at the bottom.
2. Add the launch splash (calm reveal, ~1s) to the customer app and the POS,
   and give the POS header logo room to breathe.
Both steps are idempotent.
"""
import re
import subprocess
from pathlib import Path

from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent.parent
TEAL = (104, 185, 190)

src = Image.open(ROOT / "logo.webp").convert("RGBA")
big = src.resize((1024, 1024), Image.LANCZOS)
_rgb = big.convert("RGB").filter(ImageFilter.UnsharpMask(radius=2, percent=55, threshold=2))
big = Image.merge("RGBA", (*_rgb.split(), big.split()[3]))


def icon(size, frac, bg=None):
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0) if bg is None else bg + (255,))
    d = int(round(size * frac))
    canvas.alpha_composite(big.resize((d, d), Image.LANCZOS), ((size - d) // 2,) * 2)
    return canvas


ICONS = [
    ("icon-192.png", 192, 0.84, None),
    ("icon-512.png", 512, 0.84, None),
    ("icon-maskable-512.png", 512, 0.62, TEAL),
    ("apple-touch-icon.png", 180, 0.80, TEAL),
    ("menu/icon-192.png", 192, 0.84, None),
    ("menu/icon-512.png", 512, 0.84, None),
    ("menu/icon-maskable-512.png", 512, 0.62, TEAL),
    ("menu/apple-touch-icon.png", 180, 0.80, TEAL),
]

CSS = """<style id="qs-launch-css">
#qsLaunch{position:fixed;inset:0;z-index:9998;display:flex;align-items:center;justify-content:center;pointer-events:none;opacity:1;transition:opacity .34s ease;background:radial-gradient(120% 82% at 50% 34%,#ffffff 0%,#eefbfb 46%,#ddf1f2 100%)}
#qsLaunch.qsL-out{opacity:0}
#qsLaunch .qsL-in{display:flex;flex-direction:column;align-items:center;gap:16px;animation:qsLrise .84s cubic-bezier(.2,.7,.25,1) both}
#qsLaunch img{width:min(44vw,176px);height:auto;display:block;filter:drop-shadow(0 10px 22px rgba(9,77,81,.15))}
#qsLaunch .qsL-line{width:76px;height:3px;border-radius:99px;background:rgba(14,138,144,.15);overflow:hidden}
#qsLaunch .qsL-line i{display:block;height:100%;width:100%;border-radius:99px;background:#0e8a90;animation:qsLbar .95s cubic-bezier(.4,.6,.3,1) both}
@keyframes qsLrise{0%{opacity:0;transform:translateY(10px) scale(.945)}55%{opacity:1}100%{opacity:1;transform:none}}
@keyframes qsLbar{0%{transform:scaleX(.05)}100%{transform:scaleX(1)}}
@keyframes qsLfade{from{opacity:0}to{opacity:1}}
@media (prefers-reduced-motion:reduce){#qsLaunch .qsL-in{animation:qsLfade .3s ease both}#qsLaunch .qsL-line i{animation:none;transform:none}}
</style>
"""

HTML = """<div id="qsLaunch" role="presentation" aria-hidden="true"><div class="qsL-in"><img src="{src}" alt="قشطة" width="360" height="360"><span class="qsL-line"><i></i></span></div></div>
<script>(function(){{var el=document.getElementById('qsLaunch');if(!el)return;var done=false;function hide(){{if(done)return;done=true;el.classList.add('qsL-out');setTimeout(function(){{if(el.parentNode)el.parentNode.removeChild(el)}},420)}}setTimeout(hide,1050);addEventListener('pagehide',hide);document.addEventListener('visibilitychange',function(){{if(document.hidden)hide()}})}})();</script>
"""


def add_splash(path, logo_src):
    s = path.read_text(encoding="utf-8")
    if "qsLaunch" in s:
        print("splash already in", path.name)
        return False
    i = s.index("</head>")
    s = s[:i] + CSS + s[i:]
    j = s.index("<body>") + len("<body>")
    s = s[:j] + "\n" + HTML.format(src=logo_src) + s[j:]
    path.write_text(s, encoding="utf-8")
    print("splash added to", path.name)
    return True


changed = []

for name, size, frac, bg in ICONS:
    p = ROOT / name
    im = icon(size, frac, bg)
    im.save(p, optimize=True)
    changed.append(name)
print("icons written")

if add_splash(ROOT / "index.html", "logo.webp"):
    changed.append("index.html")

h = ROOT / "index.html"
s = h.read_text(encoding="utf-8")
old = "header.top img{height:42px;width:auto;display:block}"
if old in s:
    s = s.replace(old, "header.top img{height:46px;width:auto;display:block;object-fit:contain}")
    h.write_text(s, encoding="utf-8")
    print("header logo enlarged")

if add_splash(ROOT / "menu" / "pos.html", "../logo.webp"):
    changed.append("menu/pos.html")
if add_splash(ROOT / "menu" / "app.html", "../logo.webp"):
    changed.append("menu/app.html")

pos = ROOT / "menu" / "pos.html"
s = pos.read_text(encoding="utf-8")
old = ".logo{width:38px;height:38px;"
if old in s:
    s = s.replace(old, ".logo{width:46px;height:46px;")
    pos.write_text(s, encoding="utf-8")
    changed.append("menu/pos.html")
    print("pos header logo padded")

sw = ROOT / "sw.js"
s = sw.read_text(encoding="utf-8")
new = re.sub(r"const BUILD='[^']*'", "const BUILD='%s'" % __import__("hashlib").sha1(
    (ROOT / "index.html").read_bytes()).hexdigest()[:8], s, count=1)
if new != s:
    sw.write_text(new, encoding="utf-8")
    changed.append("sw.js")
    print("service worker cache bumped")

if changed:
    subprocess.run(["git", "add"] + changed, check=True)
    subprocess.run(["git", "commit", "-m",
                    "splash: full logo + calm animated launch screen; icon and header breathing room"],
                   check=False)
    subprocess.run(["git", "push"], check=False)
    print("committed", changed)
