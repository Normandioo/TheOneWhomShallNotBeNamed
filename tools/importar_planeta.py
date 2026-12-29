"""Importa um planeta pronto como um mundo separado do Evron, em user://mundos/<pasta>/.

Entrada: PNG cinza de 16 bits, equiretangular, com norte em cima e longitude 0 no centro. A escala padrão é a do
"Heightmap with sea floor" do World Orogen (orogen.studio, Export map, Data): preto = -11.000 m, branco = +9.000 m.
Largura de 4096, 8192 ou 16384 (as maiores são reduzidas pela média).

Saída: height_4096x2048.f32 (metros, float32) e mundo.json (nome, origem e o SHA-256 da altitude, que identifica o mundo).
O banco e o relógio do mundo nascem ali quando ele é aberto (menu Mundo, Abrir outro mundo). Não toca em data/evron/.

Rodar:  python tools/importar_planeta.py mapa.png --nome "Planeta de teste"
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
import unicodedata

import numpy as np
from PIL import Image

W, H = 4096, 2048
Image.MAX_IMAGE_PIXELS = 16384 * 8192


def ler_metros(png: str, minimo: float, maximo: float) -> np.ndarray:
    img = Image.open(png)
    if not img.mode.startswith("I;16"):
        sys.exit(f"esperava um PNG cinza de 16 bits, veio {img.mode}: exporte o mapa como Data, não como Colour")
    k = img.width // W
    if k < 1 or img.size != (W * k, H * k):
        sys.exit(f"esperava {W}x{H} ou um múltiplo exato, veio {img.width}x{img.height}")
    p = np.asarray(img, dtype=np.float32).reshape(H, k, W, k).mean((1, 3))
    return minimo + p / 65535 * (maximo - minimo)


def pasta_padrao() -> str:
    if "APPDATA" not in os.environ:
        sys.exit("fora do Windows, diga a pasta com --saida (user://mundos do Godot)")
    return os.path.join(os.environ["APPDATA"], "Godot", "app_userdata", "Evron", "mundos")


def main() -> None:
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("png")
    a.add_argument("--nome", required=True)
    a.add_argument("--min", type=float, default=-11000, help="metros no preto")
    a.add_argument("--max", type=float, default=9000, help="metros no branco")
    a.add_argument("--saida", help="a pasta dos mundos (padrão: user://mundos)")
    a = a.parse_args()
    if not a.min < 0 < a.max:
        sys.exit("a escala precisa passar pelo nível do mar (0 m)")
    pasta = re.sub(r"[^a-z0-9]+", "-", unicodedata.normalize("NFKD", a.nome).encode("ascii", "ignore").decode().lower()).strip("-")
    if not pasta:
        sys.exit("o nome precisa de ao menos uma letra ou número")
    mundos = a.saida or pasta_padrao()
    destino = os.path.join(mundos, pasta)
    if os.path.exists(destino):
        sys.exit(f"já existe um mundo em {destino}: escolha outro nome")

    h = ler_metros(a.png, a.min, a.max)
    peso = np.cos(np.pi * (0.5 - (np.arange(H) + 0.5) / H))
    terra = float(((h >= 0).mean(1) * peso).sum() / peso.sum())
    print(f"altitude: {h.min():.0f} a {h.max():.0f} m; terra: {terra:.1%}")
    if not 0.01 < terra < 0.99:
        sys.exit("quase tudo terra ou quase tudo mar: confira se a escala (--min e --max) é a deste mapa")

    dados = h.astype("<f4").tobytes()
    with open(a.png, "rb") as f:
        fonte = hashlib.sha256(f.read()).hexdigest()
    info = {"formato": 1, "nome": a.nome, "id": hashlib.sha256(dados).hexdigest(),
            "origem": {"arquivo": os.path.basename(a.png), "sha256": fonte, "min_m": a.min, "max_m": a.max},
            "criado_em": int(time.time())}
    # Monta ao lado e renomeia no fim: uma queda no meio não deixa um mundo pela metade.
    parcial = f"{destino}.parcial-{os.getpid()}"
    os.makedirs(parcial)
    with open(os.path.join(parcial, "height_4096x2048.f32"), "wb") as f:
        f.write(dados)
    with open(os.path.join(parcial, "mundo.json"), "w", encoding="utf-8") as f:
        json.dump(info, f, ensure_ascii=False, indent=1)
    os.rename(parcial, destino)
    print(f"mundo criado em {destino}")


if __name__ == "__main__":
    main()
