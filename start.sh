#!/bin/sh
# cico-alpine-ptero: Alpine Linux com SSH dentro de um container Pterodactyl.
# Baseado no Harbor (https://github.com/RealTriassic/Harbor), GPL-3.0.
set -eu

BASE=$(cd "$(dirname "$0")" && pwd)
ROOT="$BASE/alpine"          # sistema Alpine
STATE="$BASE/.cico"          # proot e controle da instalação
SERVICES="$BASE/services"    # aparece como /services dentro do Alpine
CONF="$BASE/cico.conf"
CRASH_LOG="$BASE/cico.log"
PROOT="$STATE/proot"

CDN="https://dl-cdn.alpinelinux.org/alpine"
# Tenta na ordem; passa para a próxima só se o Alpine não rodar neste host.
BRANCHES="latest-stable v3.22 v3.18"
PACKAGES="bash ca-certificates dropbear dropbear-convert openssh-keygen openssh-sftp-server"

PROOT_VERSION="5.3.0"
PROOT_SHA256_x86_64="d1eb20cb201e6df08d707023efb000623ff7c10d6574839d7bb42d0adba6b4da"
PROOT_SHA256_aarch64="fa10b1a7818c2f5b1dcb5834450570c368c9ecf66d31521509621b95c4538a45"

SSH_PORT=""
SSH_HOST=""
# O painel só sai de "Iniciando" quando vê o texto que o egg espera, e não dá
# para saber qual é. Estes são os mais comuns; o cico.conf pode trocar.
PANEL_READY="Started server on port | started on port | Server started and is ready to accept connections
change this text 1 | change this text 2 | change this part | change me
Logged in as | Bot logged in as | Bot is now running | Bot started | Ready! | ready
Finished Loading | Server started | started | running | Online | online | Iniciado | iniciado"
LINK2SYMLINK=0
NO_SECCOMP=0
NOTICE=""                    # última queda, mostrada no resumo do boot

ESC=$(printf '\033')
RESET="${ESC}[0m"; BOLD="${ESC}[1m"; DIM="${ESC}[2m"
CYAN="${ESC}[36m"; BLUE="${ESC}[34m"; GREEN="${ESC}[32m"; YELLOW="${ESC}[33m"; RED="${ESC}[31m"
LOG="$STATE/install.log"

banner() {
    printf '\n%s' "$BOLD$CYAN"
    cat <<'END'
   ██████╗██╗ ██████╗ ██████╗
  ██╔════╝██║██╔════╝██╔═══██╗
  ██║     ██║██║     ██║   ██║
  ██║     ██║██║     ██║   ██║
  ╚██████╗██║╚██████╗╚██████╔╝
   ╚═════╝╚═╝ ╚═════╝ ╚═════╝
END
    printf '%s' "$BLUE"
    cat <<'END'
   █████╗ ██╗     ██████╗ ██╗███╗   ██╗███████╗
  ██╔══██╗██║     ██╔══██╗██║████╗  ██║██╔════╝
  ███████║██║     ██████╔╝██║██╔██╗ ██║█████╗
  ██╔══██║██║     ██╔═══╝ ██║██║╚██╗██║██╔══╝
  ██║  ██║███████╗██║     ██║██║ ╚████║███████╗
  ╚═╝  ╚═╝╚══════╝╚═╝     ╚═╝╚═╝  ╚═══╝╚══════╝
END
    printf '%s\n' "$RESET"
    printf '  %sLinux de verdade no seu Pterodactyl%s\n\n' "$DIM" "$RESET"
}

step() { printf '\n  %s[%s/4]%s %s%s%s\n' "$CYAN" "$1" "$RESET" "$BOLD" "$2" "$RESET"; }
ok()   { printf '        %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '        %s!%s %s\n' "$YELLOW" "$RESET" "$*"; }
die()  { printf '\n  %s✖ ERRO:%s %s\n\n' "$BOLD$RED" "$RESET" "$*" >&2; exit 1; }
# Como die, mas mostra o fim do log da instalação.
die_log() {
    printf '\n%s' "$DIM" >&2
    tail -n 15 "$LOG" >&2 || :
    printf '%s  Log completo: %s\n' "$RESET" "$LOG" >&2
    die "$@"
}

# fetch URL ARQUIVO
fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$2" "$1"
    else
        python3 -c 'import sys,urllib.request as u; u.urlretrieve(sys.argv[1], sys.argv[2])' "$1" "$2"
    fi
}

# check_sha ARQUIVO SHA256
check_sha() {
    sum=$(sha256sum "$1") || return 1
    [ "${sum%% *}" = "$2" ]
}

valid_port() {
    case "$1" in ''|*[!0-9]*|??????*) return 1 ;; esac
    [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

# Só o que cabe num domínio ou IPv4: o valor vai para o cico.conf.
valid_host() {
    case "$1" in ''|-*|*[!A-Za-z0-9.-]*) return 1 ;; esac
}

# Substitui o processo atual pelo proot. Durante a instalação, chame sempre
# dentro de ( ) para não encerrar o script.
guest() {
    set -- -w /root -b /dev -b /proc -b /sys -b "$SERVICES:/services" "$@"
    [ ! -r /etc/resolv.conf ] || set -- -b /etc/resolv.conf "$@"
    [ "$LINK2SYMLINK" = 0 ] || set -- --link2symlink "$@"
    set -- "$PROOT" -r "$ROOT" -0 --kill-on-exit "$@"
    [ "$NO_SECCOMP" = 0 ] || set -- PROOT_NO_SECCOMP=1 "$@"
    # env -i: o ambiente do Python da hospedagem não vaza para o Alpine.
    exec env -i \
        HOME=/root USER=root LANG=C.UTF-8 TERM="${TERM:-xterm-256color}" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        TZ="${TZ:-}" SERVER_IP="${SERVER_IP:-}" SERVER_PORT="${SERVER_PORT:-}" \
        SSH_PORT="$SSH_PORT" SSH_HOST="$SSH_HOST" \
        PANEL_READY="$PANEL_READY" NOTICE="$NOTICE" PROOT_TMP_DIR="$STATE/tmp" "$@"
}

# O painel só mostra linhas completas: toda pergunta termina com \n.
ask() {
    printf '\n  %s➜ %s%s\n' "$BOLD$CYAN" "$1" "$RESET"
    [ -z "${2:-}" ] || printf '    %s%s%s\n' "$DIM" "$2" "$RESET"
    IFS= read -r REPLY || die "não consegui ler a resposta do console."
    REPLY=$(printf '%s' "$REPLY" | tr -d '\r')
}

ask_secret() {
    if [ -t 0 ]; then
        trap 'stty echo' EXIT
        stty -echo
        ask "$@"
        stty echo
        trap - EXIT
    else
        ask "$@"
    fi
}

ask_settings() {
    printf '  %sPrimeira instalação%s\n' "$BOLD" "$RESET"
    printf '  Responda no campo de comando do painel e aperte Enter.\n'
    while :; do
        ask_secret "Crie a senha do root" "Mínimo de 8 caracteres"
        PASSWORD=$REPLY
        [ "${#PASSWORD}" -ge 8 ] || { warn "Senha muito curta, tente outra."; continue; }
        ask_secret "Repita a senha"
        [ "$PASSWORD" = "$REPLY" ] && break
        warn "As senhas não são iguais, comece de novo."
    done
    ok "Senha definida"
    while :; do
        if valid_port "${SERVER_PORT:-}"; then
            ask "Qual porta o SSH vai usar?" "Enter vazio usa a do painel: $SERVER_PORT"
            SSH_PORT=${REPLY:-$SERVER_PORT}
        else
            ask "Qual porta o SSH vai usar?" "Precisa ser uma porta liberada no painel"
            SSH_PORT=$REPLY
        fi
        valid_port "$SSH_PORT" && break
        warn "Porta inválida."
    done
    ok "SSH na porta $SSH_PORT"
    while :; do
        ask "Qual o endereço do servidor?" "O que aparece no painel, ex: br1.hospedagem.com (Enter vazio pula)"
        # Aceita colado com ssh://, sftp:// ou :porta.
        SSH_HOST=${REPLY#*://}
        SSH_HOST=${SSH_HOST%%[:/]*}
        [ -n "$REPLY" ] || break
        valid_host "$SSH_HOST" && break
        warn "Endereço inválido."
    done
    [ -z "$SSH_HOST" ] || ok "Endereço $SSH_HOST"
}

install_proot() {
    eval "want=\$PROOT_SHA256_$ARCH"
    step 1 "Baixando o proot $PROOT_VERSION"
    fetch "https://github.com/proot-me/proot/releases/download/v$PROOT_VERSION/proot-v$PROOT_VERSION-$ARCH-static" "$PROOT" 2>> "$LOG" \
        || die_log "falha ao baixar o proot."
    check_sha "$PROOT" "$want" || die "o proot baixado não confere com o SHA-256 esperado."
    chmod 755 "$PROOT"
    ok "Baixado e conferido"
}

# Baixa e extrai o minirootfs da branch pedida.
install_rootfs() {
    step 2 "Baixando o Alpine Linux ($1)"
    fetch "$CDN/$1/releases/$ARCH/latest-releases.yaml" "$STATE/releases.yaml" 2>> "$LOG" \
        || die_log "falha ao consultar a versão do Alpine ($1)."
    release=$(awk '
        /^-/ { flavor = ""; file = ""; branch = "" }
        $1 == "branch:" { branch = $2 }
        $1 == "flavor:" { flavor = $2 }
        $1 == "file:"   { file = $2 }
        $1 == "sha256:" && flavor == "alpine-minirootfs" { print branch, file, $2; exit }
    ' "$STATE/releases.yaml")
    read -r branch file sha <<END
$release
END
    [ -n "$sha" ] || die "não achei o minirootfs na lista de versões do Alpine."

    fetch "$CDN/$branch/releases/$ARCH/$file" "$STATE/rootfs.tar.gz" 2>> "$LOG" || die_log "falha ao baixar o Alpine."
    check_sha "$STATE/rootfs.tar.gz" "$sha" || die "o Alpine baixado não confere com o SHA-256."

    rm -rf "$ROOT"
    mkdir -p "$ROOT"
    tar -xzf "$STATE/rootfs.tar.gz" -C "$ROOT" 2>> "$LOG" || die_log "falha ao extrair o Alpine."
    rm -f "$STATE/rootfs.tar.gz" "$STATE/releases.yaml"
    mkdir -p "$ROOT/services"
    [ -e "$ROOT/etc/resolv.conf" ] || : > "$ROOT/etc/resolv.conf"
    ok "$file conferido e extraído"
}

# O Alpine extraído roda e instala pacotes neste host?
setup_packages() {
    step 3 "Atualizando o sistema e instalando os pacotes"
    printf '        %sPode levar um minuto...%s\n' "$DIM" "$RESET"
    NO_SECCOMP=0
    if ! (guest /bin/true) </dev/null >> "$LOG" 2>&1; then
        NO_SECCOMP=1
        (guest /bin/true) </dev/null >> "$LOG" 2>&1 || return 1
    fi
    (guest /sbin/apk upgrade --no-cache) </dev/null >> "$LOG" 2>&1 || return 1
    # shellcheck disable=SC2086
    (guest /sbin/apk add --no-cache $PACKAGES) </dev/null >> "$LOG" 2>&1 || return 1
    (guest /bin/sh -c 'command -v bash dropbear dropbearconvert ssh-keygen') </dev/null >> "$LOG" 2>&1 || return 1
    ok "Sistema atualizado; SSH, SFTP e bash instalados"
}

setup_ssh() {
    step 4 "Configurando o SSH"
    # O dropbearkey salva a chave com hard link, que quebra com --link2symlink.
    # ssh-keygen + dropbearconvert gravam o arquivo direto.
    (guest /bin/sh -ec '
        umask 077
        mkdir -p /etc/dropbear
        ssh-keygen -q -t ed25519 -N "" -f /etc/dropbear/tmp_key
        dropbearconvert openssh dropbear /etc/dropbear/tmp_key /etc/dropbear/cico_host_key
        rm -f /etc/dropbear/tmp_key /etc/dropbear/tmp_key.pub
        test -s /etc/dropbear/cico_host_key
        sed -i "s#^\(root:.*:\)[^:]*\$#\1/bin/bash#" /etc/passwd
        grep -qx /bin/bash /etc/shells || echo /bin/bash >> /etc/shells
    ') </dev/null >> "$LOG" 2>&1 || die_log "falha ao gerar a chave do servidor SSH."

    printf 'root:%s\n' "$PASSWORD" | (guest /bin/sh -c 'chpasswd -c sha512') >> "$LOG" 2>&1 \
        || die_log "falha ao definir a senha do root."
    PASSWORD=""
    ok "Chave do servidor e senha do root prontas"
}

install() {
    # Só apaga a pasta alpine/ se ela for resto de uma instalação nossa.
    if [ -e "$ROOT" ] && [ ! -e "$STATE/installing" ]; then
        die "a pasta $ROOT já existe e não fui eu que criei. Renomeie ou apague e tente de novo."
    fi
    ask_settings
    : > "$STATE/installing"
    : > "$LOG"

    # Com hard link de verdade não precisamos do --link2symlink.
    rm -f "$STATE/link_a" "$STATE/link_b"
    : > "$STATE/link_a"
    ln "$STATE/link_a" "$STATE/link_b" 2>/dev/null || LINK2SYMLINK=1
    rm -f "$STATE/link_a" "$STATE/link_b"

    install_proot
    ok=0
    for candidate in $BRANCHES; do
        install_rootfs "$candidate"
        if setup_packages; then ok=1; break; fi
        warn "O Alpine $branch não funcionou aqui, tentando uma versão mais antiga."
    done
    [ "$ok" = 1 ] || die_log "nenhuma versão do Alpine funcionou."
    setup_ssh

    cat > "$CONF" <<END
# Porta do SSH. Reinicie o servidor depois de mudar.
SSH_PORT=$SSH_PORT
# Endereço do servidor, só para mostrar o comando pronto no boot.
SSH_HOST=$SSH_HOST
# Se o painel ficar em "Iniciando", tire o # e ponha o texto "done" do egg.
#PANEL_READY="texto"
# Detectados na instalação; normalmente não precisa mexer.
LINK2SYMLINK=$LINK2SYMLINK
NO_SECCOMP=$NO_SECCOMP
END
    : > "$STATE/installed"
    rm -f "$STATE/installing"
    printf '\n  %s✔ Instalação concluída!%s\n' "$BOLD$GREEN" "$RESET"
}

# Roda dentro do Alpine. Reescrito a cada boot para acompanhar este script.
write_init() {
    mkdir -p "$ROOT/usr/local/sbin"
    cat > "$ROOT/usr/local/sbin/cico-init" <<'INIT'
#!/bin/sh
LOGS=/var/log/cico
ESC=$(printf '\033')
RESET="${ESC}[0m"; BOLD="${ESC}[1m"; DIM="${ESC}[2m"
CYAN="${ESC}[36m"; GREEN="${ESC}[32m"; RED="${ESC}[31m"
row() { printf '  %s%s%s %s\n' "$CYAN" "$1" "$RESET" "$2"; }
mkdir -p "$LOGS"

# supervise NOME COMANDO...: mantém o comando rodando, com log próprio.
supervise() {
    name=$1; shift
    log="$LOGS/$name.log"
    delay=1
    while :; do
        size=$(wc -c 2>/dev/null < "$log" || echo 0)
        [ "$size" -lt 5000000 ] || mv -f "$log" "$log.old"
        echo "--- $(date '+%F %T') iniciando $name" >> "$log"
        started=$(date +%s)
        "$@" >> "$log" 2>&1 < /dev/null
        echo "--- $(date '+%F %T') $name saiu com código $?" >> "$log"
        # Caiu logo depois de subir: espera cada vez mais, até 60s.
        if [ $(( $(date +%s) - started )) -ge 60 ]; then
            delay=1
        elif [ "$delay" -lt 60 ]; then
            delay=$(( delay * 2 ))
            [ "$delay" -le 60 ] || delay=60
        fi
        sleep "$delay"
    done
}

supervise ssh dropbear -F -E -r /etc/dropbear/cico_host_key -p "$SSH_PORT" -T 4 -K 60 &

names=""
for service in /services/*.sh; do
    [ -f "$service" ] || continue
    name=$(basename "$service" .sh)
    [ "$name" != ssh ] || name=ssh-servico
    names="$names $name"
    if [ "$(head -c 2 "$service")" = '#!' ]; then
        chmod +x "$service"
        supervise "$name" "$service" &
    else
        supervise "$name" /bin/sh "$service" &
    fi
done

sleep 2

# Mostra ao painel os textos de "iniciado" mais comuns e limpa a tela.
CLEAR="${ESC}[H${ESC}[2J${ESC}[3J"
printf '%s\n' "$PANEL_READY"
printf '%s' "$CLEAR"
cat /usr/local/share/cico-banner

line="  $DIM──────────────────────────────────────────────────$RESET"
echo
echo "$line"
row "Alpine  " "$(cat /etc/alpine-release)"
if nc -z 127.0.0.1 "$SSH_PORT" 2>/dev/null; then
    row "SSH     " "${GREEN}● no ar$RESET na porta $SSH_PORT"
    row "Entrar  " "${BOLD}ssh -p $SSH_PORT root@${SSH_HOST:-ENDERECO_DO_PAINEL}$RESET"
else
    row "SSH     " "${RED}● não respondeu$RESET na porta $SSH_PORT"
    tail -n 5 "$LOGS/ssh.log"
fi
row "Serviços" "${names:-nenhum ainda, coloque um .sh em services/}"
row "Logs    " "$LOGS"
[ -z "$NOTICE" ] || row "Aviso   " "$NOTICE"
echo "$line"
cmd() { printf '    %s%s%s : %s\n' "$BOLD" "$1" "$RESET" "$2"; }
echo
echo "  Alguns comandos úteis para começar:"
echo
cmd "apk add [pacote]   " "instala um pacote"
cmd "apk del [pacote]   " "remove um pacote"
cmd "apk update         " "atualiza a lista de pacotes"
cmd "apk upgrade        " "atualiza os pacotes instalados"
cmd "apk search [nome]  " "procura um pacote"
cmd "apk info [pacote]  " "mostra informações de um pacote"
cmd "passwd             " "troca a senha do root"
echo

# Um "exit" no console não pode derrubar o SSH e os serviços.
fast=0
while [ "$fast" -lt 3 ]; do
    started=$(date +%s)
    # +m: sem isso o shell vira dono do console e, se o Alpine cair, o próximo
    # não consegue mais ler o que você digita.
    /bin/ash +m -il
    if [ $(( $(date +%s) - started )) -lt 2 ]; then fast=$(( fast + 1 )); else fast=0; fi
    echo "Shell do console fechou. Para desligar, use o Stop do painel."
    sleep 1
done
echo "Console sem entrada; o SSH e os serviços continuam rodando."
wait
INIT
    chmod 755 "$ROOT/usr/local/sbin/cico-init"

    mkdir -p "$ROOT/usr/local/share" "$ROOT/etc/profile.d"
    banner > "$ROOT/usr/local/share/cico-banner"
    cat > "$ROOT/etc/profile.d/cico.sh" <<'PROFILE'
# Criado pelo cico-alpine-ptero a cada boot.
PS1='\[\e[1;36m\]\u@alpine\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
alias ls='ls --color=auto' ll='ls -lah'
PROFILE
    # Só troca a mensagem de login padrão, nunca uma sua.
    if [ ! -s "$ROOT/etc/motd" ] || grep -q 'Welcome to Alpine' "$ROOT/etc/motd"; then
        banner > "$ROOT/etc/motd"
    fi
}

note() {
    printf '[cico] %s\n' "$*"
    if [ "$(wc -c 2>/dev/null < "$CRASH_LOG" || echo 0)" -gt 1000000 ]; then
        mv -f "$CRASH_LOG" "$CRASH_LOG.old" || :
    fi
    # Disco cheio não pode derrubar o servidor.
    { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$CRASH_LOG"; } 2>/dev/null || :
}

# Quantos processos o Linux já matou aqui por falta de RAM (cgroup v2 ou v1).
oom_kills() {
    n=$(cat /sys/fs/cgroup/memory.events /sys/fs/cgroup/memory/memory.oom_control 2>/dev/null \
        | awk '$1 == "oom_kill" { print $2; exit }') || :
    echo "${n:-0}"
}

# Enquanto o Alpine roda: anota falta de RAM e o último sinal de vida.
watch_health() {
    before=$(oom_kills)
    while kill -0 "$$" 2>/dev/null; do
        : > "$STATE/running" || :
        sleep 10
        now=$(oom_kills)
        [ "$now" -le "$before" ] || note "FALTOU RAM: o Linux matou $((now - before)) processo(s)."
        before=$now
    done
}

# Sem o proot, o que sobrou do Alpine não funciona e ainda segura a porta.
kill_leftovers() {
    for proc in /proc/[0-9]*; do
        exe=$(readlink "$proc/exe" 2>/dev/null) || continue
        case "$exe" in
            "$STATE"/*|"$ROOT"/*) kill -9 "${proc#/proc/}" 2>/dev/null || : ;;
        esac
    done
}

# Mantém o Alpine no ar até o Stop do painel.
run_forever() {
    if [ -e "$STATE/running" ]; then
        NOTICE="o container inteiro caiu após $(date -r "$STATE/running" '+%F %T') (Kill, host reiniciou ou faltou RAM)"
        note "$NOTICE"
    fi
    tty_mode=$(stty -g 2>/dev/null) || tty_mode=""
    stopping=0
    delay=5
    # O Stop chega ao grupo todo: o cico-init morre, o proot sai e voltamos aqui.
    trap 'stopping=1' INT TERM
    while :; do
        started=$(date +%s)
        oom=$(oom_kills)
        watch_health </dev/null &
        watcher=$!
        code=0
        (guest /bin/sh /usr/local/sbin/cico-init) || code=$?
        kill "$watcher" 2>/dev/null || :
        wait "$watcher" 2>/dev/null || :
        kill_leftovers
        [ -z "$tty_mode" ] || stty "$tty_mode" 2>/dev/null || :
        if [ "$stopping" = 1 ]; then break; fi

        # Durou bastante: queda isolada. Caiu logo: espera cada vez mais.
        if [ $(( $(date +%s) - started )) -ge 60 ]; then
            delay=5
        else
            delay=$(( delay * 2 ))
            [ "$delay" -le 60 ] || delay=60
        fi
        why="código $code"
        [ "$(oom_kills)" -le "$oom" ] || why="$why, faltou RAM"
        NOTICE="o Alpine caiu em $(date '+%F %T') ($why)"
        note "$NOTICE. Subindo de novo em ${delay}s..."
        sleep "$delay" || :
        if [ "$stopping" = 1 ]; then break; fi
    done
    rm -f "$STATE/running"
    echo "Desligado."
    exit 0
}

ARCH=$(uname -m)
case "$ARCH" in
    x86_64|aarch64) ;;
    *) die "processador não suportado: $ARCH" ;;
esac

mkdir -p "$STATE/tmp" "$SERVICES"
banner
[ -e "$STATE/installed" ] || install

[ -r "$CONF" ] || die "não achei o $CONF."
# shellcheck disable=SC1090
. "$CONF"
valid_port "$SSH_PORT" || die "SSH_PORT inválida em $CONF."

write_init
run_forever
