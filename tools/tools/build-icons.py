"""Build the Qeshta PWA icons from logo.webp.

The logo is a teal disc that fills its frame edge to edge, so a launcher or
splash mask (circle, squircle, adaptive icon) cuts the crown at the top and the
smile at the bottom. Every icon here re-composites the logo with breathing room
instead: transparent margin for the "any" icons, a solid brand-teal field with
the logo inside the adaptive safe zone for the maskable and iOS icons.
"""
from pathlib import Path
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent.parent
TEAL = (104, 185, 190)

src = Image.open(ROOT / "logo.webp").convert("RGBA")
W = 1024
big = src.resize((W, W), Image.LANCZOS)
rgb = big.convert("RGB").filter(ImageFilter.UnsharpMask(radius=2, percent=55, threshold=2))
big = Image.merge("RGBA", (*rgb.split(), big.split()[3]))


def build(size: int, frac: float, bg=None) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0) if bg is None else bg + (255,))
    d = int(round(size * frac))
    canvas.alpha_composite(big.resize((d, d), Image.LANCZOS), ((size - d) // 2,) * 2)
    return canvas


TARGETS = [
    ("icon-192.png", 192, 0.84, None),
    ("icon-512.png", 512, 0.84, None),
    ("icon-maskable-512.png", 512, 0.62, TEAL),
    ("apple-touch-icon.png", 180, 0.80, TEAL),
    ("menu/icon-192.png", 192, 0.84, None),
    ("menu/icon-512.png", 512, 0.84, None),
    ("menu/icon-maskable-512.png", 512, 0.62, TEAL),
    ("menu/apple-touch-icon.png", 180, 0.80, TEAL),
]

for name, size, frac, bg in TARGETS:
    build(size, frac, bg).save(ROOT / name, optimize=True)
    print("wrote", name)
