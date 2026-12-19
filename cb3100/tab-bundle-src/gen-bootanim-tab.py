#!/usr/bin/env python3
"""1366x768 landscape bootanimation.zip from a genuine Tab wallpaper.

Usage: gen-bootanim-tab.py <bundle_media_dir> <out_zip>
Picks dex_wallpaper*.webp first, else first wallpaper. SamsungOne font
from media/fonts when present. Stored (uncompressed) zip, desc 1366 768 24.
"""
import io, sys, zipfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageEnhance

W, H, FPS = 1366, 768, 24
media = Path(sys.argv[1]); out = Path(sys.argv[2])
walls = sorted((media / "wallpapers").glob("*"))
if not walls:
    print("no wallpapers in bundle media", file=sys.stderr); sys.exit(1)
wall_path = next((w for w in walls if "dex_wallpaper" in w.name), walls[0])
print("wallpaper:", wall_path.name)
wall = Image.open(wall_path).convert("RGB")
scale = max(W / wall.width, H / wall.height)
wall = wall.resize((int(wall.width * scale + 0.5), int(wall.height * scale + 0.5)))
x = (wall.width - W) // 2; y = (wall.height - H) // 2
wall = wall.crop((x, y, x + W, y + H))

font_path = media / "fonts/SamsungOneUI-Regular.ttf"
def font(size):
    try: return ImageFont.truetype(str(font_path), size)
    except Exception: return ImageFont.load_default()

def frame(alpha, darken):
    img = ImageEnhance.Brightness(wall).enhance(darken)
    d = ImageDraw.Draw(img, "RGBA")
    for text, f, yy in (("Galaxy Tab S12 Ultra", font(64), H // 2 - 60),
                        ("Tab software for Dell Chromebook 3100", font(28), H // 2 + 30)):
        bbox = d.textbbox((0, 0), text, font=f)
        d.text(((W - (bbox[2] - bbox[0])) // 2, yy), text, font=f, fill=(255, 255, 255, alpha))
    return img

parts = {"part0": [frame(int(255 * i / 11), 0.55 + 0.45 * i / 11) for i in range(12)],
         "part1": [frame(255, 1.0)] * 6}
with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_STORED) as z:
    z.writestr("desc.txt", f"{W} {H} {FPS}\np 1 0 part0\np 0 0 part1\n")
    for name, frames in parts.items():
        for i, fr in enumerate(frames):
            buf = io.BytesIO(); fr.save(buf, "PNG")
            z.writestr(f"{name}/frame{i:04d}.png", buf.getvalue())
print("wrote", out, out.stat().st_size)
