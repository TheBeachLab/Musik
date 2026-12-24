"""Builds everything that shows the Musik note besides the main icon: the coloured icons of the icon picker,
the logo of the launch and login screens, the picture of notifications and the small icon of the README.

    python3 Design/Musik/build-colour-icons.py            (from the root of the repository)
"""
import json
import shutil
from pathlib import Path

from PIL import Image, ImageDraw

DESIGN = Path('Design/Musik')
ASSETS = Path('AmperfyKit/Assets')
CATALOG = ASSETS / 'Assets.xcassets'
GLYPH = Image.open(DESIGN / 'musik-note-single-glyph.png').convert('RGBA').getchannel('A')
N = GLYPH.size[0]
ORANGE = ((255, 168, 56), (255, 106, 0))
# name: the colour of the icon bundle; the pictures of the picker go from a lighter to a darker tone of it
COLOURS = {
  'Blue': (0, 136, 255), 'Teal': (0, 200, 200), 'Green': (48, 199, 88), 'Yellow': (255, 204, 0),
  'Red': (255, 66, 69), 'Pink': (255, 55, 95), 'Purple': (190, 60, 235),
}


def mix(colour, other, share):
  return tuple(round(a + (b - a) * share) for a, b in zip(colour, other))


def gradient(top, bottom):
  column = Image.new('RGB', (1, N))
  for y in range(N):
    column.putpixel((0, y), mix(top, bottom, y / (N - 1)))
  return column.resize((N, N)).convert('RGBA')


def drawn(back, note):
  image, layer = gradient(*back), gradient(*note)
  layer.putalpha(GLYPH)
  image.alpha_composite(layer)
  return image


def rounded(size, ss=4):
  mask = Image.new('L', (size * ss, size * ss), 0)
  ImageDraw.Draw(mask).rounded_rectangle(
    [0, 0, size * ss - 1, size * ss - 1], radius=int(size * ss * 0.2237), fill=255
  )
  return mask.resize((size, size), Image.LANCZOS)


WHITE, BLACK = (255, 255, 255), (0, 0, 0)
DARK = ((40, 40, 44), (18, 18, 20))

for name, colour in COLOURS.items():
  bundle = ASSETS / f'Musik{name}.icon'
  shutil.rmtree(bundle, ignore_errors=True)
  shutil.copytree(ASSETS / 'Musik.icon', bundle)
  spec = json.loads((bundle / 'icon.json').read_text())
  fill = 'srgb:%.5f,%.5f,%.5f,1.00000' % tuple(c / 255 for c in colour)
  spec['fill'] = {'automatic-gradient': fill}
  for special in spec['groups'][0]['layers'][0]['fill-specializations']:
    if special.get('appearance') == 'dark':
      special['value'] = {'solid': fill}
  (bundle / 'icon.json').write_text(json.dumps(spec, indent=2) + '\n')

  tones = (mix(colour, WHITE, 0.22), mix(colour, BLACK, 0.08))
  pictures = {'': drawn(tones, (WHITE, WHITE)), 'Dark': drawn(DARK, tones)}
  imageset = CATALOG / f'Musik{name}Preview.imageset'
  imageset.mkdir(exist_ok=True)
  contents = json.loads((CATALOG / 'MusikPreview.imageset' / 'Contents.json').read_text())
  for entry in contents['images']:
    size = 60 * int(entry['scale'][0])
    dark = 'Dark' if 'appearances' in entry else ''
    small = pictures[dark].resize((size, size), Image.LANCZOS)
    small.putalpha(rounded(size))
    entry['filename'] = entry['filename'].replace('Musik', f'Musik{name}', 1)
    small.save(imageset / entry['filename'])
  (imageset / 'Contents.json').write_text(json.dumps(contents, indent=2) + '\n')

# The logo without colour: black for light screens, white for dark ones
for filename, tone in (('Logo 1.png', 0), ('Logo.png', 255)):
  logo = Image.new('RGBA', (N, N), (tone, tone, tone, 255))
  logo.putalpha(GLYPH)
  logo.save(CATALOG / 'Icon-monocolor.imageset' / filename)

icon = drawn(ORANGE, (WHITE, WHITE))
icon.convert('RGB').save(CATALOG / 'Icon-1024.imageset' / 'Icon-1024.png')
readme = icon.resize((80, 80), Image.LANCZOS)
readme.putalpha(rounded(80))
readme.save(Path('.github/Icon-40.png'))
