"""cico-alpine-ptero: roda o start.sh local; se ele não existir, baixa do GitHub."""
import os
import signal
import subprocess
import sys
import urllib.request

URL = "https://raw.githubusercontent.com/Cicodevada/cico-alpine-ptero/main/start.sh"
BASE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(BASE, "start.sh")


def baixar():
    print("start.sh não encontrado, baixando do GitHub...", flush=True)
    with urllib.request.urlopen(URL, timeout=60) as resposta:
        dados = resposta.read()
    if not dados.startswith(b"#!/bin/sh"):
        raise RuntimeError("o arquivo baixado não parece ser o start.sh")
    # Só vira start.sh depois de baixar inteiro.
    with open(SCRIPT + ".tmp", "wb") as f:
        f.write(dados)
    os.replace(SCRIPT + ".tmp", SCRIPT)


def main():
    if not os.path.exists(SCRIPT):
        try:
            baixar()
        except Exception as e:
            print(f"ERRO ao baixar {URL}: {e}")
            print("Envie o start.sh pelo painel, na mesma pasta do app.py.")
            return 1

    processo = subprocess.Popen(["/bin/sh", SCRIPT], cwd=BASE)

    # O start.sh vira o proot (exec), que ignora SIGINT/SIGTERM mas encerra
    # tudo com SIGQUIT. Sem isto o botão Stop do painel ficaria preso.
    def parar(_sinal, _frame):
        processo.send_signal(signal.SIGQUIT)

    signal.signal(signal.SIGINT, parar)
    signal.signal(signal.SIGTERM, parar)
    return processo.wait()


if __name__ == "__main__":
    sys.exit(main())
