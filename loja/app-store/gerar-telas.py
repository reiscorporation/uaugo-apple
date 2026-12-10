"""Capturas da App Store (iPhone 6,9"/6,7": 1290 x 2796).

Uso: coloque as capturas do iPhone em loja/app-store/capturas/ com os nomes
01.png, 02.png ... (a legenda de cada uma está em LEGENDAS) e rode:
    python loja/app-store/gerar-telas.py
Saída: loja/app-store/telas/NN.png, prontas para enviar no App Store Connect.

Fundo marinho #0F1B2D, destaque laranja #FF7A1A e o logotipo do UauGo junto
do nome (regra da marca: "UauGo" sempre com o logo).
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

AQUI = Path(__file__).resolve().parent
RAIZ = AQUI.parents[1]
W, H = 1290, 2796
MARINHO = (15, 27, 45)
LARANJA = (255, 122, 26)
BRANCO = (255, 255, 255)

LEGENDAS = {
    "01": ("Navegação por voz", "curva a curva, com radares e alertas"),
    "02": ("Viaje em comboio", "crie a expedição e convide o grupo"),
    "03": ("Clima e custos", "chuva, combustível e pedágios na rota"),
    "04": ("Navegação 3D", "a pista e as curvas à sua frente"),
    "05": ("Planeje a viagem", "rota, horário de chegada e turismo"),
    "06": ("Seu caminho, do seu jeito", "Casa, Trabalho e locais salvos"),
}


def fonte(tam):
    for nome in ("segoeuib.ttf", "arialbd.ttf"):
        try:
            return ImageFont.truetype(nome, tam)
        except OSError:
            pass
    return ImageFont.load_default()


def arredondar(img, raio):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, *img.size), raio, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def tela(origem: Path, titulo: str, sub: str) -> Image.Image:
    img = Image.new("RGB", (W, H), MARINHO)
    d = ImageDraw.Draw(img)
    # Logotipo + nome (sempre juntos).
    logo = Image.open(RAIZ / "assets/branding/uaugo_marca.png").convert("RGBA")
    logo = logo.resize((150, 150), Image.LANCZOS)
    f_marca = fonte(84)
    larg = 150 + 24 + d.textlength("UauGo", font=f_marca)
    x0 = int((W - larg) / 2)
    img.paste(logo, (x0, 110), logo)
    d.text((x0 + 174, 185), "UauGo", font=f_marca, fill=BRANCO, anchor="lm")
    # Legenda.
    d.text((W / 2, 395), titulo, font=fonte(92), fill=LARANJA, anchor="mm")
    d.text((W / 2, 500), sub, font=fonte(54), fill=BRANCO, anchor="mm")
    # Captura do app, com cantos arredondados.
    cap = Image.open(origem).convert("RGB")
    alvo_h = H - 640 - 90
    alvo_w = int(cap.width * alvo_h / cap.height)
    if alvo_w > W - 120:
        alvo_w = W - 120
        alvo_h = int(cap.height * alvo_w / cap.width)
    cap = arredondar(cap.resize((alvo_w, alvo_h), Image.LANCZOS), 60)
    borda = Image.new("RGBA", (alvo_w + 16, alvo_h + 16), (0, 0, 0, 0))
    ImageDraw.Draw(borda).rounded_rectangle((0, 0, alvo_w + 15, alvo_h + 15), 68,
                                            fill=(255, 255, 255, 60))
    x, y = (W - alvo_w) // 2, 640
    img.paste(borda, (x - 8, y - 8), borda)
    img.paste(cap, (x, y), cap)
    return img


def main():
    entrada = Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "capturas"
    saida = Path(sys.argv[2]) if len(sys.argv) > 2 else AQUI / "telas"
    saida.mkdir(parents=True, exist_ok=True)
    feitas = 0
    for arq in sorted(entrada.glob("*.png")) + sorted(entrada.glob("*.jpg")) + sorted(entrada.glob("*.jpeg")):
        chave = arq.stem[:2]
        if chave not in LEGENDAS:
            continue
        titulo, sub = LEGENDAS[chave]
        tela(arq, titulo, sub).save(saida / f"{chave}.png")
        feitas += 1
        print("ok", saida / f"{chave}.png")
    if not feitas:
        print("Nenhuma captura em", entrada)


if __name__ == "__main__":
    main()
