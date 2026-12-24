"""Musik icon, second round: a plain musical note, smooth shapes, white on orange."""
import math, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = Path(sys.argv[1]); SS = 4; N = 1024

def ellipse(cx, cy, rx, ry, deg, steps=240):
    a = math.radians(deg)
    return [(cx + rx * math.cos(t) * math.cos(a) - ry * math.sin(t) * math.sin(a),
             cy + rx * math.cos(t) * math.sin(a) + ry * math.sin(t) * math.cos(a))
            for t in (2 * math.pi * i / steps for i in range(steps))]

def bezier(p0, c1, c2, p3, steps=60):
    pts = []
    for i in range(steps + 1):
        t = i / steps; u = 1 - t
        pts.append(tuple(u**3 * p0[k] + 3 * u * u * t * c1[k] + 3 * u * t * t * c2[k] + t**3 * p3[k] for k in (0, 1)))
    return pts

W = 0.34    # stem width, in units of the note head's half width
RX, RY, TILT = 1.0, 0.74, -22
_a = math.radians(TILT)
XR = math.hypot(RX * math.cos(_a), RY * math.sin(_a))            # where the head is widest
YR = (RX * RX - RY * RY) * math.sin(_a) * math.cos(_a) / XR      # and at which height
DX, DY, TOP, BEAM = 3.05, -0.62, -4.25, 1.0                      # second note, stem top, beam thickness
SLOPE = DY / DX
def beam_y(x): return TOP + SLOPE * (x - (XR - W))
DOUBLE = [
    ellipse(0, 0, RX, RY, TILT),
    [(XR - W, YR), (XR, YR), (XR, beam_y(XR)), (XR - W, beam_y(XR - W))],
    ellipse(DX, DY, RX, RY, TILT),
    [(DX + XR - W, DY + YR), (DX + XR, DY + YR), (DX + XR, beam_y(DX + XR)), (DX + XR - W, beam_y(DX + XR - W))],
    [(XR - W, beam_y(XR - W)), (DX + XR, beam_y(DX + XR)), (DX + XR, beam_y(DX + XR) + BEAM), (XR - W, beam_y(XR - W) + BEAM)],
]
SINGLE = [
    ellipse(0, 0, RX, RY, TILT),
    [(XR - W, YR), (XR, YR), (XR, -4.55), (XR - W, -4.55)],
    bezier((XR, -4.55), (XR + 0.12, -3.55), (XR + 2.02, -3.35), (XR + 1.37, -1.35))
    + bezier((XR + 1.37, -1.35), (XR + 1.69, -2.55), (XR + 0.77, -3.05), (XR, -3.25)),
]

def fitted(shapes, box_w, box_h):
    xs = [x for s in shapes for x, _ in s]; ys = [y for s in shapes for _, y in s]
    k = min(box_w / (max(xs) - min(xs)), box_h / (max(ys) - min(ys)))
    ox = N / 2 - k * (max(xs) + min(xs)) / 2; oy = N / 2 - k * (max(ys) + min(ys)) / 2
    return [[(ox + k * x, oy + k * y) for x, y in s] for s in shapes]

def mask(shapes, soften=9):
    m = Image.new('L', (N * SS, N * SS), 0); d = ImageDraw.Draw(m)
    for s in shapes:
        d.polygon([(x * SS, y * SS) for x, y in s], fill=255)
    # rounds every corner and fills the inner ones a little
    m = m.filter(ImageFilter.GaussianBlur(soften * SS)).point(lambda v: 255 if v >= 128 else 0)
    return m.resize((N, N), Image.LANCZOS)

def gradient(top, bottom):
    col = Image.new('RGB', (1, N))
    for y in range(N):
        t = y / (N - 1)
        col.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return col.resize((N, N))

def squircle():
    m = Image.new('L', (N * SS, N * SS), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, N * SS - 1, N * SS - 1], radius=int(N * SS * 0.2237), fill=255)
    return m.resize((N, N), Image.LANCZOS)

ORANGE = ((255, 168, 56), (255, 106, 0))

def icon(shapes, name, box=(560, 600)):
    glyph_mask = mask(fitted(shapes, *box))
    img = gradient(*ORANGE).convert('RGBA')
    shadow = Image.new('RGBA', (N, N), (120, 40, 0, 0))
    shadow.putalpha(glyph_mask.filter(ImageFilter.GaussianBlur(14)).point(lambda v: int(v * 0.28)))
    img.alpha_composite(shadow, (0, 10))
    white = Image.new('RGBA', (N, N), (255, 255, 255, 255)); white.putalpha(glyph_mask)
    img.alpha_composite(white)
    glyph = Image.new('RGBA', (N, N), (255, 255, 255, 255)); glyph.putalpha(glyph_mask)
    glyph.save(OUT / f'{name}-glyph.png')            # the layer an .icon bundle takes
    img.putalpha(squircle()); img.save(OUT / f'{name}.png')
    return img

variants = [('1', icon(DOUBLE, 'musik-note-double')), ('2', icon(SINGLE, 'musik-note-single', box=(470, 620)))]
pad, cell, small = 70, 460, 120
sheet = Image.new('RGB', (pad + len(variants) * (cell + pad), pad + cell + 70 + small + pad), (242, 242, 247))
d = ImageDraw.Draw(sheet)
try: font = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc', 44)
except Exception: font = ImageFont.load_default()
for i, (label, img) in enumerate(variants):
    x = pad + i * (cell + pad)
    big = img.resize((cell, cell), Image.LANCZOS); sheet.paste(big, (x, pad), big)
    d.text((x + cell / 2 - 12, pad + cell + 10), label, fill=(60, 60, 67), font=font)
    tiny = img.resize((small, small), Image.LANCZOS); sheet.paste(tiny, (x + (cell - small) // 2, pad + cell + 70), tiny)
sheet.save(OUT / 'musik-note-proposals.png')
print('written')
