#!/usr/bin/env python3
"""스샷 앱 아이콘 만들기.

AI로 생성한 원본(흰 배경 jpg)에서 코발트 본체만 오려 내고,
macOS 아이콘 격자(1024 캔버스 안 824 본체)에 맞춘 뒤
맥용 AppIcon.icns 와 윈도우용 app.ico 를 만든다.

사용: python3 tools/make-icon.py tools/icon-source.jpg AppIcon-1024.png AppIcon.icns ../windows/app.ico
필요: Pillow, macOS iconutil
"""
import subprocess, sys, tempfile, os
from PIL import Image, ImageDraw, ImageFilter

src, out_png, out_icns, out_ico = sys.argv[1:5]
im = Image.open(src).convert("RGB")
W, H = im.size
px = im.load()

# 1) 본체 경계: 파란 기운(b-r)이 뚜렷한 픽셀
barrier = Image.new("L", (W, H), 0)
bp = barrier.load()
for y in range(H):
    for x in range(W):
        r, g, b = px[x, y]
        if b - r > 40:
            bp[x, y] = 255
# 2) 바깥(배경·그림자)을 모서리에서 채우고, 나머지(본체 + 안쪽 흰 괄호)를 본체로 본다
ImageDraw.floodfill(barrier, (0, 0), 128)
body = barrier.point(lambda v: 0 if v == 128 else 255)
bbox = body.getbbox()

# 3) 가장자리 반투명: 바깥과 맞닿은 1~2px 은 파란 기운으로 알파를 추정
alpha = Image.new("L", (W, H), 0)
ap, mp = alpha.load(), body.load()
for y in range(H):
    for x in range(W):
        if mp[x, y]:
            ap[x, y] = 255
        else:
            r, g, b = px[x, y]
            ap[x, y] = max(0, min(255, int((b - r) / 150 * 255)))
alpha = alpha.filter(ImageFilter.MaxFilter(1))

# 가장자리 픽셀은 흰 배경이 섞인 색이라 본체 색으로 되돌린다(un-premultiply over white)
rgba = Image.new("RGBA", (W, H))
op = rgba.load()
for y in range(H):
    for x in range(W):
        a = ap[x, y]
        r, g, b = px[x, y]
        if 0 < a < 255:
            k = a / 255
            r, g, b = (max(0, min(255, int((c - (1 - k) * 255) / k))) for c in (r, g, b))
        op[x, y] = (r, g, b, a)
rgba = rgba.crop(bbox)

# 4) 격자 맞춤 + 옅은 그림자
S, BODY = 1024, 824
rgba = rgba.resize((BODY, BODY), Image.LANCZOS)
canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sh = Image.new("RGBA", (BODY, BODY), (0, 0, 0, 80))
sh.putalpha(rgba.getchannel("A").point(lambda v: v * 80 // 255))
shadow.paste(sh, ((S - BODY) // 2, (S - BODY) // 2 + 10), sh)
shadow = shadow.filter(ImageFilter.GaussianBlur(14))
canvas.alpha_composite(shadow)
canvas.alpha_composite(rgba, ((S - BODY) // 2, (S - BODY) // 2))
canvas.save(out_png)

# 5) 맥 .icns
with tempfile.TemporaryDirectory() as d:
    iconset = os.path.join(d, "AppIcon.iconset")
    os.mkdir(iconset)
    for base in (16, 32, 128, 256, 512):
        canvas.resize((base, base), Image.LANCZOS).save(f"{iconset}/icon_{base}x{base}.png")
        canvas.resize((base * 2, base * 2), Image.LANCZOS).save(f"{iconset}/icon_{base}x{base}@2x.png")
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out_icns], check=True)

# 6) 윈도우 .ico (윈도우는 본체를 꽉 채운 쪽이 작은 크기에서 잘 보여 여백을 줄인다)
win = canvas.crop(((S - BODY) // 2 - 20, (S - BODY) // 2 - 20, (S + BODY) // 2 + 20, (S + BODY) // 2 + 30))
win = win.resize((256, 256), Image.LANCZOS)
win.save(out_ico, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
print("ok", out_png, out_icns, out_ico)
