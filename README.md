# cico-alpine-ptero

Alpine Linux com SSH, SFTP e serviços automáticos dentro de um servidor Pterodactyl que só roda Python. Não precisa de root na hospedagem.

> Confira os termos da sua hospedagem antes de usar: muitas só permitem rodar o bot.

## Instalar

1. Envie o `app.py` pelo painel e defina-o como arquivo principal.
2. Inicie o servidor. Se não houver um `start.sh` ao lado, ele é baixado do GitHub; se houver, o local é usado.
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

## Arquivos

| Caminho | O que é |
|---|---|
| `alpine/` | O sistema |
| `services/` | Seus serviços |
| `cico.conf` | Porta e endereço do SSH |
| `.cico/` | proot e controle da instalação |

- **Atualizar o start.sh:** apague-o e reinicie. O Alpine e seus dados ficam.
- **Atualizar pacotes:** a instalação já atualiza tudo; depois, use `apk update && apk upgrade`. A versão do Alpine é a mais recente no dia da instalação e não muda sozinha.
- **Reinstalar do zero (apaga tudo do Alpine):** apague `alpine/` e `.cico/`.

## Limites

Sem Docker, sem systemd e sem root real. Só funcionam as portas liberadas no painel.

## Licença

GPL-3.0. Baseado no [Harbor](https://github.com/RealTriassic/Harbor), de RealTriassic e colaboradores.
