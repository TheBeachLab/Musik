"""Builds the files the app needs from the chosen drawing (the single note)."""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw
design, upstream_icon = Path(sys.argv[1]), Path(sys.argv[2])
glyph = Image.open(design / 'musik-note-single-glyph.png').convert('RGBA')
N = glyph.size[0]; alpha = glyph.getchannel('A')
ORANGE = (255, 128, 15)

icon = design / 'app-icon' / 'Musik.icon'; (icon / 'Assets').mkdir(parents=True, exist_ok=True)
glyph.save(icon / 'Assets' / 'Logo.png')
spec = json.loads((upstream_icon / 'icon.json').read_text())
colour = 'srgb:%.5f,%.5f,%.5f,1.00000' % tuple(c / 255 for c in ORANGE)
spec['fill'] = {'automatic-gradient': colour}
layer = spec['groups'][0]['layers'][0]
layer['position']['translation-in-points'] = [0, 0]
for special in layer['fill-specializations']:
    if special.get('appearance') == 'dark':
        special['value'] = {'solid': colour}
(icon / 'icon.json').write_text(json.dumps(spec, indent=2) + '\n')

def squircle(size, ss=4):
    m = Image.new('L', (size * ss, size * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size * ss - 1, size * ss - 1], radius=int(size * ss * 0.2237), fill=255)
    return m.resize((size, size), Image.LANCZOS)

def gradient(top, bottom):
    col = Image.new('RGB', (1, N))
    for y in range(N):
        t = y / (N - 1); col.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return col.resize((N, N)).convert('RGBA')

def preview(back, fore):
    img = gradient(*back); layer = gradient(*fore); layer.putalpha(alpha); img.alpha_composite(layer); return img

light = preview(((255, 168, 56), (255, 106, 0)), ((255, 255, 255), (255, 255, 255)))
dark = preview(((40, 40, 44), (18, 18, 20)), ((255, 160, 60), (255, 112, 8)))
imageset = design / 'app-icon' / 'MusikPreview.imageset'; imageset.mkdir(parents=True, exist_ok=True)
images = []
for scale, size, suffix in (('1x', 60, '@1x'), ('2x', 120, ''), ('3x', 180, '@3x')):
    for name, img, extra in (('MusikPreview', light, {}), ('MusikPreviewDark', dark, {'appearances': [{'appearance': 'luminosity', 'value': 'dark'}]})):
        small = img.resize((size, size), Image.LANCZOS); small.putalpha(squircle(size))
        filename = f'{name}{suffix}.png'; small.save(imageset / filename)
        images.append({**extra, 'filename': filename, 'idiom': 'universal', 'scale': scale})
(imageset / 'Contents.json').write_text(json.dumps({'images': images, 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
sheet = Image.new('RGB', (2 * 180 + 60, 220), (136, 136, 136))
for i, n in enumerate(('MusikPreview@3x.png', 'MusikPreviewDark@3x.png')):
    p = Image.open(imageset / n); sheet.paste(p, (20 + i * 200, 20), p)
sheet.save(sys.argv[3])
print('built:', sorted(str(p.relative_to(design)) for p in (design / 'app-icon').rglob('*') if p.is_file()))
