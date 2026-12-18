#!/usr/bin/env python3
"""Generate bootanimation.zip: S26 wallpaper_001 darkened + Galaxy S26 text (SamsungOneUI font)."""
import zipfile, io
from PIL import Image, ImageDraw, ImageFont, ImageEnhance

W, H = 1080, 2340
base = Image.open('assets/media/wallpapers/wallpaper_001.webp').convert('RGB').resize((W, H))
base = ImageEnhance.Brightness(base).enhance(0.55)
font_path = 'assets/fonts/SamsungOneUI-Regular.ttf'
def frame(alpha):
    img = base.copy()
    d = ImageDraw.Draw(img, 'RGBA')
    f1 = ImageFont.truetype(font_path, 120)
    f2 = ImageFont.truetype(font_path, 64)
    for text, f, y in (("Galaxy S26", f1, H//2 - 120), ("SAMSUNG", f2, H//2 + 60)):
        w = d.textlength(text, font=f)
        d.text(((W - w)//2, y), text, font=f, fill=(255, 255, 255, int(255 * alpha)))
    return img
z = zipfile.ZipFile('assets/bootanim/bootanimation.zip', 'w', zipfile.ZIP_STORED)
z.writestr('desc.txt', f"{W} {H} 24\np 1 0 part0\np 0 0 part1\n")
for i in range(12):
    buf = io.BytesIO(); frame((i + 1) / 12).save(buf, 'PNG')
    z.writestr(f'part0/{i:03d}.png', buf.getvalue())
for i in range(24):
    buf = io.BytesIO(); frame(1.0).save(buf, 'PNG')
    z.writestr(f'part1/{i:03d}.png', buf.getvalue())
z.close()
print("bootanimation.zip written")
