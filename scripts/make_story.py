# /// script
# dependencies = ["reportlab", "arabic-reshaper", "python-bidi", "pymupdf"]
# ///
"""Run 'uv run scripts/make_story.py' on macOS to rebuild the two editions and previews."""
from pathlib import Path
from random import Random

import arabic_reshaper
import pymupdf
from bidi.algorithm import get_display
from reportlab.lib.colors import HexColor
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas

assets = Path(__file__).resolve().parents[1] / 'packages/flutter_pdfview/example/assets'
previews = assets / 'coast'
previews.mkdir(exist_ok=True)
for font in ['Tahoma', 'Tahoma Bold']:
    pdfmetrics.registerFont(TTFont(font, f'/System/Library/Fonts/Supplemental/{font}.ttf'))

# Each spread has a time, a title and two lines of the story in both languages.
pages = [
    ('05:40', 'First light', 'The lighthouse blinks one last time.', 'Below it, a little red boat slips out to sea.',
     'أول الضوء', 'تومض المنارة للمرة الأخيرة.', 'ومن تحتها يبحر قارب أحمر صغير.'),
    ('09:15', 'A fair wind', 'The sail fills with a snap. Two gulls', 'follow us beyond the headland.',
     'ريح طيبة', 'ينتفخ الشراع فجأة مع هبّة الريح.', 'ويتبعنا نورسان إلى ما وراء الرأس البحري.'),
    ('12:30', 'The quiet cove', 'We drop anchor in a glassy bay.', 'Our shadows swim along the seabed.',
     'الخليج الهادئ', 'نلقي المرساة في خليج صافٍ كالزجاج.', 'وتسبح ظلالنا على قاع البحر.'),
    ('18:20', 'Homeward', 'The wind dies. We take up the oars', 'and row a golden path back to shore.',
     'طريق العودة', 'تسكن الريح فنمسك بالمجاديف،', 'ونسلك درباً من ذهب نحو الشاطئ.'),
    ('21:05', 'Night watch', 'A white beam sweeps across the water.', 'The lighthouse has found us again.',
     'حارس الليل', 'يمسح شعاع أبيض وجه الماء.', 'لقد عثرت علينا المنارة من جديد.'),
]
# Sky, sun, distant hills, sea, near shore.
palettes = [
    ('ffb082','ffefb5','c26b58','327883','18384b'),
    ('8bd1e0','fff3ce','43879a','12607c','103851'),
    ('ffe4a7','fff9d3','65a89b','169988','12454a'),
    ('f77552','ffcc59','a94348','743851','322849'),
    ('192748','fcf4c8','364973','205376','101e39'),
]


def illustration(c, index):
    sky, sun, hills, sea, rock = palettes[index]
    rng = Random(index)
    def fill(color):
        c.setFillColor(HexColor('#' + color))
    def rect(color, x, y, w, h):
        fill(color)
        c.rect(x, y, w, h, fill=1, stroke=0)
    def shape(color, *points):
        path = c.beginPath()
        path.moveTo(*points[0])
        for point in points[1:]:
            path.lineTo(*point)
        fill(color)
        c.drawPath(path, fill=1, stroke=0)
    def circle(color, x, y, radius):
        fill(color)
        c.circle(x, y, radius, stroke=0, fill=1)

    rect(sky, 0, 212, 400, 388)
    if index == 4:
        for _ in range(67):
            circle(sun, rng.randrange(400), rng.randrange(398, 600), rng.uniform(.3, 1.3))
    x, y, radius = [(260, 412, 83), (93, 495, 54), (196, 500, 73),
                    (185, 381, 108), (305, 512, 41)][index]
    circle(sun, x, y, radius)
    if index == 4:
        circle(sky, x-17, y+9, radius-3)
    else:
        for _ in range(12):
            rect('fff3ce', rng.randrange(390), rng.randrange(426, 580), rng.randrange(12, 88), 1.5)
    shape(hills, (0, 355), (0, 408), (46, 415), (119, 384), (152, 392),
          (233, 361), (326, 405), (368, 412), (400, 435), (400, 355))
    rect(sea, 0, 212, 400, 145)
    for _ in range(112):
        xx, yy = rng.randrange(400), rng.randrange(215, 357)
        rect(sun if abs(xx-x) < (370-yy)*.44 else hills, xx, yy, rng.randrange(4, 40), rng.uniform(.6, 2))
    if index in (0, 2, 4):
        shape(rock, (0, 327), (0, 418), (69, 415), (106, 377), (152, 364), (187, 337))
        shape(rock, (400, 212), (400, 306), (356, 291), (325, 255), (203, 212))
    else:
        shape(rock, (400, 331), (400, 466), (378, 448), (361, 402), (325, 391), (287, 347))
    if index in (0, 4):
        if index == 4:
            shape('f5da98', (74, 508), (400, 485), (400, 451), (74, 501))
        shape('ffefd6', (40, 403), (54, 495), (74, 495), (88, 403))
        shape('ed573e', (46, 442), (50, 470), (78, 470), (82, 442))
        rect(rock, 47, 491, 34, 7)
        rect(rock, 51, 498, 26, 18)
        rect('ffda73', 56, 498, 16, 15)
        shape(rock, (46, 516), (64, 533), (82, 516))
        rect(rock, 61, 403, 7, 19)
    for xx, yy, s in [(169, 533, 1.0), (196, 553, .65)] if index != 4 else []:
        shape(rock, (xx-18*s, yy+6*s), (xx, yy), (xx+17*s, yy+9*s),
              (xx+5*s, yy-1*s), (xx, yy-6*s), (xx-6*s, yy))
    c.saveState()
    c.translate(*[(238, 305), (205, 267), (261, 323), (132, 293), (169, 277)][index])
    scale = [0.51, 1.37, .72, .9, .6][index]
    c.scale(scale, scale)
    shape('f45134', (-56, 14), (51, 14), (39, 0), (-35, 0))
    rect(rock, -57, 14, 110, 4)
    rect(rock, 2, 18, 3, 124)
    if index != 3:
        shape('fffae5', (-56, 25), (-2, 137), (-2, 25))
        shape('ffc35b', (11, 113), (44, 25), (11, 25))
    shape('fc5a3d', (4, 143), (25, 137), (4, 131))
    c.restoreState()


for rtl in (False, True):
    filename = assets / ('demo-rtl.pdf' if rtl else 'coast.pdf')
    c = Canvas(str(filename), pagesize=(400, 600), invariant=True)
    c.setTitle('يوم على الساحل' if rtl else 'A day on the coast')
    for i, page in enumerate(pages):
        c.setFillColor(HexColor('#fff9ec'))
        c.rect(0, 0, 400, 600, fill=1, stroke=0)
        illustration(c, i)
        c.setFillColor(HexColor('#95432b'))
        c.setFont('Helvetica-Bold', 12)
        c.drawString(26, 176, page[0])
        c.drawRightString(374, 176, f'0{i+1}   /   05')
        c.setFillColor(HexColor('#172d39'))
        for j, line in enumerate(page[4:] if rtl else page[1:4]):
            y = [123, 80, 51][j]
            if rtl:
                c.setFont('Tahoma' if j else 'Tahoma Bold', 17 if j else 31)
                c.drawRightString(374, y, get_display(arabic_reshaper.reshape(line)))
            else:
                c.setFont('Times-Roman' if j else 'Times-Bold', 19 if j else 39)
                c.drawString(26, y, line)
        c.showPage()
    c.save()
    with pymupdf.open(filename) as doc:
        for page in doc:
            page.get_pixmap(matrix=pymupdf.Matrix(2.4, 2.4)).save(
                previews / f'{"ar" if rtl else "en"}{page.number}.png')
