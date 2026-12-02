# Gera os ícones sazonais do UauGo (Natal, Páscoa, Sexta-feira Santa) a partir
# do desenho do ícone normal (assets/branding/uaugo_icone.svg): mesma seta e
# mesmo rastro, cores da marca (#0F1B2D marinho, #FF7A1A laranja) + enfeite.
# Uso: python scripts/gerar-icones-sazonais.py <pasta de saída>
# Saída: icone_<nome>.png (1024x1024, fundo cheio) e icone_<nome>_fg.png
# (frente com transparência, para o ícone adaptativo do Android).
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 4096  # desenha grande e reduz (bordas lisas)
K = S / 100  # o desenho original é 100x100
NAVY = (15, 27, 45, 255)
ORANGE = (255, 122, 26, 255)
WHITE = (255, 255, 255, 255)

DOTS = [(24.0, 82.0), (30.3, 70.0), (42.7, 63.7), (56.0, 59.3), (68.8, 53.6), (76.0, 42.3)]
ARROW = [(76, 14), (89, 40), (76, 34), (63, 40)]


def P(x, y):
    return (x * K, y * K)


def circle(d, cx, cy, r, fill):
    d.ellipse([P(cx - r, cy - r), P(cx + r, cy + r)], fill=fill)


def arrow(d, fill=ORANGE):
    d.polygon([P(*p) for p in ARROW], fill=fill)


def natal(d, img):
    # Pisca-pisca: o rastro alterna vermelho, verde e dourado, com brilho.
    cores = [(230, 57, 70, 255), (46, 196, 102, 255), (255, 200, 61, 255)]
    glow = Image.new('RGBA', img.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    for i, (x, y) in enumerate(DOTS):
        c = cores[i % 3]
        circle(gd, x, y, 7, c[:3] + (110,))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(K * 2.2)))
    for i, (x, y) in enumerate(DOTS):
        circle(d, x, y, 4, cores[i % 3])
    arrow(d)
    # Gorro do Papai Noel na ponta da seta, caído para a direita.
    red = (214, 40, 57, 255)
    d.polygon([P(66.5, 20.5), P(85.5, 20.5), P(86.5, 13), P(89.5, 10.5), P(83, 7.5), P(77, 6)], fill=red)
    d.rounded_rectangle([P(64.5, 18.5), P(87.5, 24.5)], radius=3 * K, fill=WHITE)
    circle(d, 89.5, 11, 3.2, WHITE)
    # Flocos de neve discretos no fundo.
    for (x, y, r) in [(18, 22, 1.4), (34, 12, 1.0), (50, 30, 1.2), (12, 48, 1.0), (86, 70, 1.3), (60, 84, 1.0), (40, 40, 0.8)]:
        circle(d, x, y, r, (255, 255, 255, 170))


def pascoa(d, img):
    # Rastro de ovinhos de Páscoa (laranja da marca + tons pastel).
    cores = [ORANGE, (255, 183, 197, 255), (160, 210, 255, 255), (255, 224, 130, 255), (180, 235, 190, 255), ORANGE]
    for i, (x, y) in enumerate(DOTS):
        egg = Image.new('RGBA', (int(12 * K), int(14 * K)), (0, 0, 0, 0))
        ed = ImageDraw.Draw(egg)
        ed.ellipse([0, 0, 9 * K, 11.5 * K], fill=cores[i])
        # faixa decorativa
        ed.rectangle([0, 5 * K, 9 * K, 6.6 * K], fill=(255, 255, 255, 200))
        ed2 = Image.new('L', egg.size, 0)
        ImageDraw.Draw(ed2).ellipse([0, 0, 9 * K, 11.5 * K], fill=255)
        egg.putalpha(Image.composite(egg.getchannel('A'), Image.new('L', egg.size, 0), ed2))
        egg = egg.rotate(-15 + i * 6, resample=Image.BICUBIC, expand=True)
        img.alpha_composite(egg, (int(x * K - egg.width / 2), int(y * K - egg.height / 2)))
    # Orelhas de coelho atrás da seta.
    for side, ang in ((-1, -14), (1, 14)):
        ear = Image.new('RGBA', (int(9 * K), int(19 * K)), (0, 0, 0, 0))
        ed = ImageDraw.Draw(ear)
        ed.ellipse([0, 0, 9 * K, 19 * K], fill=WHITE)
        ed.ellipse([2.4 * K, 2.6 * K, 6.6 * K, 15.6 * K], fill=(255, 183, 197, 255))
        ear = ear.rotate(-ang, resample=Image.BICUBIC, expand=True)
        cx, cy = 76 + side * 5, 16
        img.alpha_composite(ear, (int(cx * K - ear.width / 2), int(cy * K - ear.height / 2)))
    arrow(d)


def sexta_santa(d, img):
    # Sóbrio: o rastro em tom mais calmo, luz suave atrás de uma cruz fina
    # no alto à esquerda e a seta da marca.
    lilac = (170, 140, 210, 255)
    glow = Image.new('RGBA', img.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    circle(gd, 30, 30, 15, (150, 120, 200, 90))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(K * 6)))
    w = 2.6
    d.rounded_rectangle([P(30 - w / 2, 14), P(30 + w / 2, 46)], radius=w / 2 * K, fill=WHITE)
    d.rounded_rectangle([P(21, 22 - w / 2), P(39, 22 + w / 2)], radius=w / 2 * K, fill=WHITE)
    for i, (x, y) in enumerate(DOTS):
        circle(d, x, y, 4, lilac if i < 3 else ORANGE)
    arrow(d)


def render(fn, full: bool):
    img = Image.new('RGBA', (S, S), NAVY if full else (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    fn(d, img)
    return img.resize((1024, 1024), Image.LANCZOS)


def fg(fn):
    # Frente do ícone adaptativo: o desenho reduzido a 66% no centro (área
    # segura do Android), fundo transparente.
    art = render(fn, False)
    small = art.resize((676, 676), Image.LANCZOS)
    out = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
    out.alpha_composite(small, (174, 174))
    return out


def instalar(raiz='.'):
    """Copia os ícones para o Android (mipmap/drawable) e o iPhone
    (conjuntos alternativos no Assets.xcassets) e para a prévia no app."""
    import json
    r = Path(raiz)
    res = r / 'android/app/src/main/res'
    dens = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
    prev = r / 'assets/branding/sazonais'
    prev.mkdir(parents=True, exist_ok=True)
    for name, fn, ios in [('natal', natal, 'IconNatal'), ('pascoa', pascoa, 'IconPascoa'),
                          ('sexta_santa', sexta_santa, 'IconSextaSanta')]:
        full = render(fn, True).convert('RGB')
        art = render(fn, False)
        for d, k in dens.items():
            full.resize((round(48 * k), round(48 * k)), Image.LANCZOS).save(
                res / f'mipmap-{d}/ic_launcher_{name}.png')
            art.resize((round(108 * k), round(108 * k)), Image.LANCZOS).save(
                res / f'drawable-{d}/ic_launcher_{name}_fg.png')
        (res / f'mipmap-anydpi-v26/ic_launcher_{name}.xml').write_text(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '  <background android:drawable="@color/ic_launcher_background"/>\n'
            '  <foreground>\n'
            f'      <inset android:drawable="@drawable/ic_launcher_{name}_fg" android:inset="16%" />\n'
            '  </foreground>\n'
            '</adaptive-icon>\n', encoding='utf-8')
        s = r / f'ios/Runner/Assets.xcassets/{ios}.appiconset'
        s.mkdir(parents=True, exist_ok=True)
        full.save(s / 'icon.png')
        (s / 'Contents.json').write_text(json.dumps({
            'images': [{'filename': 'icon.png', 'idiom': 'universal',
                        'platform': 'ios', 'size': '1024x1024'}],
            'info': {'author': 'xcode', 'version': 1}}, indent=2), encoding='utf-8')
        full.resize((192, 192), Image.LANCZOS).save(prev / f'{name}.png')
    print('instalado')


if __name__ == '__main__' and sys.argv[1:2] == ['--instalar']:
    instalar()
elif __name__ == '__main__':
    outdir = Path(sys.argv[1] if len(sys.argv) > 1 else 'assets/branding/sazonais')
    outdir.mkdir(parents=True, exist_ok=True)
    for name, fn in [('natal', natal), ('pascoa', pascoa), ('sexta_santa', sexta_santa)]:
        render(fn, True).convert('RGB').save(outdir / f'icone_{name}.png')
        fg(fn).save(outdir / f'icone_{name}_fg.png')
        print('ok', name)
