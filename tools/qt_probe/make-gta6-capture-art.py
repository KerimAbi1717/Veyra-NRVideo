# Draws this build's own icon, logos and dusk wordmark. Everything here is original: an
# HDMI plug seen from the front with a play mark in it, and the app name in plain Inter
# type. No third-party logo, lettering or artwork is used. Needs rsvg-convert and Inter.
#
#   assets/gta6-capture-card.svg / .png / .ico     icon, 16..256 px (up to 24 px: simpler, larger plug)
#   qml/Veyra/logo.png, logo-dusk.png, logo-light.png   the icon on the 3:2 canvas the interface lays out
#   qml/Veyra/intro-classic-outline.png            its outline, for ClassicIntro.qml
#   qml/Veyra/wordmark-dusk*.png                   the app name for HomePage (dusk) and DuskIntro.qml;
#                                                  file names and canvas 1164x969 are those the QML expects
import io
import struct
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
QML = ROOT / 'qml/Veyra'
ASSETS = ROOT / 'assets'
STEM = 'gta6-capture-card'

DEFS = '''<defs>
<linearGradient id="tile" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#17343B"/><stop offset="1" stop-color="#091619"/></linearGradient>
<linearGradient id="plug" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#62EBD8"/><stop offset="1" stop-color="#2FC3AF"/></linearGradient>
</defs>'''
# The plug's face: straight top, lower corners cut, as an HDMI connector has them.
FULL = '''<rect x="8" y="8" width="240" height="240" rx="54" fill="url(#tile)"/>
<rect x="10" y="10" width="236" height="236" rx="52" fill="none" stroke="#3FD9C4" stroke-opacity=".38" stroke-width="4"/>
<path d="M50 74H206Q216 74 216 84V140Q216 145 212 149L183 178Q179 182 174 182H82Q77 182 73 178L44 149Q40 145 40 140V84Q40 74 50 74Z" fill="url(#plug)"/>
<path d="M110 98Q110 92 115.500 95L157 121.500Q163 126 157 130.500L115.500 157Q110 160 110 154Z" fill="#0B1D21"/>'''
SMALL = '''<rect x="0" y="0" width="256" height="256" rx="56" fill="url(#tile)"/>
<path d="M32 56H224V152L184 200H72L32 152Z" fill="#3FD9C4"/>
<path d="M102 80V176L172 128Z" fill="#0B1D21"/>'''


def svg(body, view='0 0 256 256'):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}">{DEFS}{body}</svg>\n'


def render(text, width, height):
    png = subprocess.run(['rsvg-convert', '-w', str(width), '-h', str(height)], input=text.encode(),
                         stdout=subprocess.PIPE, check=True).stdout
    return Image.open(io.BytesIO(png)).convert('RGBA')


def png_bytes(image):
    out = io.BytesIO()
    image.save(out, 'PNG', optimize=True)
    return out.getvalue()


# --- icon ---------------------------------------------------------------------------------
(ASSETS / f'{STEM}.svg').write_text(svg(FULL), encoding='utf-8', newline='\n')
render(svg(FULL), 512, 512).save(ASSETS / f'{STEM}.png', optimize=True)
frames = [(n, png_bytes(render(svg(SMALL if n <= 24 else FULL), n, n)))
          for n in (16, 20, 24, 32, 40, 48, 64, 96, 128, 256)]
offset = 6 + 16 * len(frames)
head, data = struct.pack('<HHH', 0, 1, len(frames)), b''
for n, blob in frames:
    head += struct.pack('<BBBBHHII', n % 256, n % 256, 0, 0, 1, 32, len(blob), offset + len(data))
    data += blob
(ASSETS / f'{STEM}.ico').write_bytes(head + data)

# --- in-app logo: 3:2 canvas, the tile as tall as it allows ------------------------------------
CANVAS = '-56.5 5 369 246'
for name in ('logo.png', 'logo-dusk.png', 'logo-light.png'):
    render(svg(FULL, CANVAS), 720, 480).save(QML / name, optimize=True)
OUTLINE = FULL.replace('url(#tile)', 'none').replace('url(#plug)', 'none').replace('#0B1D21', 'none') \
    .replace(' stroke="#3FD9C4" stroke-opacity=".38" stroke-width="4"', '')
render(svg(f'<g stroke="#FFFFFF" stroke-width="4">{OUTLINE}</g>', CANVAS), 720, 480) \
    .save(QML / 'intro-classic-outline.png', optimize=True)

# --- dusk wordmark: three lines, one layer each ---------------------------------------------------
W, H = 1164, 969
FONT = '/usr/share/fonts/opentype/inter/Inter-ExtraBold.otf'
TOP, BOTTOM = (244, 255, 253), (63, 217, 196)
shade = Image.new('RGB', (1, H))
shade.putdata([tuple(round(a + (b - a) * y / (H - 1)) for a, b in zip(TOP, BOTTOM)) for y in range(H)])
shade = shade.resize((W, H))
words = []
for name, word in (('wordmark-dusk-n.png', 'GTA 6'), ('wordmark-dusk-r.png', 'CAPTURE'), ('wordmark-dusk-veyra.png', 'CARD')):
    probe = ImageFont.truetype(FONT, 1000).getbbox(word)
    font = ImageFont.truetype(FONT, 1000 * (W - 24) / (probe[2] - probe[0]))   # every line spans the canvas
    words.append((name, word, font, font.getbbox(word)))
gap = (H - 8 - sum(box[3] - box[1] for *_, box in words)) / 2
whole, y = Image.new('RGBA', (W, H)), 4.0
for name, word, font, box in words:
    mask = Image.new('L', (W, H))
    ImageDraw.Draw(mask).text((12 - box[0], round(y) - box[1]), word, font=font, fill=255)
    y += box[3] - box[1] + gap
    text = shade.convert('RGBA')
    text.putalpha(mask)
    # A soft dark edge keeps the letters readable in front of DuskIntro's sun.
    layer = Image.new('RGBA', (W, H), (27, 16, 48, 0))
    layer.putalpha(mask.filter(ImageFilter.GaussianBlur(12)).point(lambda a: min(255, round(a * 1.3))))
    layer.alpha_composite(text)
    layer.save(QML / name, optimize=True)
    whole.alpha_composite(layer)
whole.save(QML / 'wordmark-dusk.png', optimize=True)
# The glow is the wordmark's box grown by 186/1164 of its width on every side, at half size.
PAD = 186
glow = Image.new('RGBA', (W + 2 * PAD, H + 2 * PAD), (63, 217, 196, 0))
alpha = Image.new('L', glow.size)
alpha.paste(whole.getchannel('A'), (PAD, PAD))
glow.putalpha(alpha.filter(ImageFilter.GaussianBlur(46)))
glow.resize((768, 670), Image.LANCZOS).save(QML / 'wordmark-dusk-glow.png', optimize=True)
