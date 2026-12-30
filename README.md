# cico-alpine-ptero

Alpine Linux com SSH, SFTP e serviços automáticos dentro de um servidor Pterodactyl de Python ou de jogo (testado em SA-MP). Não precisa de root na hospedagem.

> Confira os termos da sua hospedagem antes de usar: muitas só permitem rodar o bot.

## Instalar

1. **Servidor de Python:** envie o `app.py` e defina-o como arquivo principal.
   **Outros (SA-MP, etc.):** envie o `start.sh` com o nome do arquivo que o painel inicia, por exemplo `samp03svr`.
2. Inicie o servidor. O `app.py` usa o `start.sh` ao lado dele ou, se não houver, baixa do GitHub.
3. No console, responda a senha do root, a porta do SSH (Enter usa a porta principal do painel) e o endereço do servidor.

Depois, do seu PC:

```sh
ssh -p PORTA root@ENDERECO
```

O painel pode guardar no histórico do console o que você digita. Para garantir, troque a senha com `passwd` depois de entrar por SSH.

## Serviços

Cada `.sh` em `services/` (ou `/services` dentro do Alpine) inicia no boot e reinicia se cair. O comando precisa ficar em primeiro plano, sem `&`:

```sh
#!/bin/sh
cd /root/meu-bot
exec python3 bot.py
```

Reinicie o servidor depois de criar ou remover um serviço. Os logs ficam em `/var/log/cico/`. O Stop do painel encerra tudo na hora, então pare bancos de dados antes.

## Se cair

- **Um serviço ou o SSH cai:** ele reinicia sozinho.
- **O Alpine inteiro cai:** o `start.sh` limpa o que sobrou e sobe tudo de novo.
- **O container inteiro morre:** só o painel ou a hospedagem podem religar.

O `cico.log` registra cada queda e avisa quando foi falta de RAM.

## O painel fica em "Iniciando"

Funciona do mesmo jeito, mas o painel está esperando um texto no console. O script já mostra os mais comuns; se nenhum servir, pergunte à hospedagem qual é o texto "done" do egg e ponha em `PANEL_READY="..."` no `cico.conf`.

## Arquivos

| Caminho | O que é |
|---|---|
| `alpine/` | O sistema |
| `services/` | Seus serviços |
| `cico.conf` | Porta e endereço do SSH |
| `cico.log` | Quedas e avisos de falta de RAM |
| `.cico/` | proot e controle da instalação |

- **Atualizar:** troque o `start.sh` (ou o arquivo que você renomeou) pelo novo e reinicie. O Alpine e seus dados ficam.
- **Atualizar pacotes:** a instalação já atualiza tudo; depois, use `apk update && apk upgrade`. A versão do Alpine é a mais recente no dia da instalação e não muda sozinha.
- **Reinstalar do zero (apaga tudo do Alpine):** apague `alpine/` e `.cico/`.

## Limites

Sem Docker, sem systemd e sem root real. Só funcionam as portas liberadas no painel.

## Licença

GPL-3.0. Baseado no [Harbor](https://github.com/RealTriassic/Harbor), de RealTriassic e colaboradores.
