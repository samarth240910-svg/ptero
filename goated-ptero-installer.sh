#!/usr/bin/env bash
# ==========================================================
#  GOATED PTERO INSTALLER
#  Launcher: fetches the installer payload and runs it
# ==========================================================
set -euo pipefail

VERSION="1.0.0"

# ---------- Config (override with env vars if needed) ----------
HOST="${GOATED_HOST:-run.nobitahost.in}"
URL="https://${HOST}"
IP="${GOATED_IP:-65.0.86.121}"
LOCL_IP="${GOATED_LOCAL_IP:-10.1.0.29}"
UA="${GOATED_UA:-Bane-VIP-Agent}"          # kept as-is: the server may check it
CONNECT_TIMEOUT="${GOATED_CONNECT_TIMEOUT:-10}"
MAX_TIME="${GOATED_MAX_TIME:-90}"
KEEP_NETRC="${KEEP_NETRC:-0}"              # 1 = write creds to ~/.netrc (old behaviour)

# ---------- Terminal capability detection ----------
ncolors=0
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    ncolors="$(tput colors 2>/dev/null || echo 0)"
fi
[[ "$ncolors" =~ ^[0-9]+$ ]] || ncolors=0

cols="$(tput cols 2>/dev/null || echo 80)"
[[ "$cols" =~ ^[0-9]+$ ]] || cols=80

if (( ncolors >= 256 )); then
    R=$'\033[1;38;5;196m'; G=$'\033[1;38;5;82m';  Y=$'\033[1;38;5;220m'
    C=$'\033[1;38;5;51m';  P=$'\033[1;38;5;201m'; VIOLET=$'\033[1;38;5;135m'
    NEON=$'\033[1;38;5;198m'; W=$'\033[1;38;5;255m'; DG=$'\033[0;38;5;244m'
    NC=$'\033[0m'
elif (( ncolors >= 8 )); then
    R=$'\033[1;31m'; G=$'\033[1;32m'; Y=$'\033[1;33m'; C=$'\033[1;36m'
    P=$'\033[1;35m'; VIOLET=$'\033[1;35m'; NEON=$'\033[1;35m'
    W=$'\033[1;37m'; DG=$'\033[0;37m'; NC=$'\033[0m'
else
    R=''; G=''; Y=''; C=''; P=''; VIOLET=''; NEON=''; W=''; DG=''; NC=''
fi

# ---------- Helpers ----------
rep() { local s; printf -v s '%*s' "$2" ''; printf '%s' "${s// /$1}"; }   # rep CHAR COUNT

die() { printf '\n %s[!] ERROR:%s %s\n\n' "$R" "$NC" "$*" >&2; exit 1; }

step() { printf '\n %s[%s] %s%s\n' "$Y" "$1" "$2" "$NC"; }

row() {  # row GLYPH LABEL VALUE [COLOR]
    printf ' %s%s %-16s:%s %s%s%s\n' "$DG" "$1" "$2" "$NC" "${4:-$W}" "$3" "$NC"
}

# Centered row inside the box. $1 = plain text (for width), $2 = coloured text
BOX_W=78
box_row() {
    local plain="$1" colored="$2"
    local free=$(( BOX_W - ${#plain} ))
    (( free < 0 )) && free=0
    local left=$(( free / 2 )) right=$(( free - free / 2 ))
    printf '%s║%s%*s%s%*s%s║%s\n' "$VIOLET" "$NC" "$left" '' "$colored" "$right" '' "$VIOLET" "$NC"
}

BANNER=(
" ██████╗  ██████╗  █████╗ ████████╗███████╗██████╗ "
"██╔════╝ ██╔═══██╗██╔══██╗╚══██╔══╝██╔════╝██╔══██╗"
"██║  ███╗██║   ██║███████║   ██║   █████╗  ██║  ██║"
"██║   ██║██║   ██║██╔══██║   ██║   ██╔══╝  ██║  ██║"
"╚██████╔╝╚██████╔╝██║  ██║   ██║   ███████╗██████╔╝"
" ╚═════╝  ╚═════╝ ╚═╝  ╚═╝   ╚═╝   ╚══════╝╚═════╝ "
)

render_header() {
    if [[ -t 1 ]]; then clear 2>/dev/null || true; fi
    local now; now="$(date '+%Y-%m-%d %H:%M:%S')"
    echo

    if (( cols >= 52 )); then
        local indent line i=0
        local grad=(196 202 208 214 220 226)
        printf -v indent '%*s' $(( (cols - 51) / 2 )) ''
        for line in "${BANNER[@]}"; do
            if (( ncolors >= 256 )); then
                printf '%s\033[1;38;5;%sm%s\033[0m\n' "$indent" "${grad[i]}" "$line"
            else
                printf '%s%s%s%s\n' "$indent" "$Y" "$line" "$NC"
            fi
            i=$(( i + 1 ))
        done
        printf '%s%sP T E R O   I N S T A L L E R%s\n' "$indent" "$P" "$NC"
        echo
    else
        printf ' %sGOATED PTERO INSTALLER%s\n\n' "$Y" "$NC"
    fi

    if (( cols >= 80 )); then
        printf '%s╔%s╗%s\n' "$VIOLET" "$(rep '═' "$BOX_W")" "$NC"
        box_row "GOATED PTERO INSTALLER  -  VIP ELITE ACCESS" \
                "${P}GOATED PTERO INSTALLER${NEON}  -  ${Y}VIP ELITE ACCESS${NC}"
        box_row "v${VERSION}  |  SECURE LAUNCHER  |  ${now}" \
                "${DG}v${VERSION}${NC}  ${W}|${NC}  ${G}SECURE LAUNCHER${NC}  ${W}|${NC}  ${DG}${now}${NC}"
        printf '%s╚%s╝%s\n' "$VIOLET" "$(rep '═' "$BOX_W")" "$NC"
    else
        printf ' %sv%s | SECURE LAUNCHER | %s%s\n' "$DG" "$VERSION" "$now" "$NC"
    fi

    printf '\n%s%s★ ★ ★  VIP ACCESS PROTOCOL ACTIVATED  ★ ★ ★%s\n' "$Y" "   " "$NC"
}

# ---------- Temp workspace (always cleaned up) ----------
tmpdir="$(mktemp -d)"
cleanup() { rm -rf -- "$tmpdir"; }
trap cleanup EXIT
payload="$tmpdir/payload.sh"
errfile="$tmpdir/curl.err"

# ==========================================================
render_header

# ---------- Network diagnostics ----------
printf '\n %s◉ NETWORK ROUTE DIAGNOSTICS%s\n' "$C" "$NC"
row "├─" "Public Endpoint" "$IP"
row "├─" "Local Gateway"  "$LOCL_IP"
row "├─" "Target Host"    "$HOST"
row "└─" "Transport"      "HTTPS / TLS" "$G"
printf '%s%s%s\n' "$DG" "$(rep '─' $(( cols < 78 ? cols : 78 )))" "$NC"

# ---------- [1/3] Preflight ----------
step "1/3" "PREFLIGHT"
command -v curl >/dev/null 2>&1 || die "curl is not installed (try: apt install -y curl)"
printf ' %s├─ curl available%s              %sOK%s\n' "$DG" "$NC" "$G" "$NC"
if [[ $EUID -ne 0 ]]; then
    printf ' %s├─ running as root%s             %sNO - installer will likely need sudo/root%s\n' "$DG" "$NC" "$Y" "$NC"
else
    printf ' %s├─ running as root%s             %sOK%s\n' "$DG" "$NC" "$G" "$NC"
fi

# ---------- [2/3] Authenticate + fetch ----------
step "2/3" "AUTHENTICATION & UPLINK"
printf ' %s├─ Linking VIP credentials...%s ' "$DG" "$NC"

if [[ "$KEEP_NETRC" == "1" ]]; then
    netrc="${HOME}/.netrc"
    touch "$netrc"; chmod 600 "$netrc"
    grep -vF "machine ${HOST} " "$netrc" > "$tmpdir/netrc.new" || true
    printf 'machine %s login %s password %s\n' "$HOST" "$IP" "$LOCL_IP" >> "$tmpdir/netrc.new"
    cat "$tmpdir/netrc.new" > "$netrc"
else
    netrc="$tmpdir/netrc"
    ( umask 077; printf 'machine %s login %s password %s\n' "$HOST" "$IP" "$LOCL_IP" > "$netrc" )
fi
printf '%sREADY%s\n' "$G" "$NC"

printf ' %s├─ Establishing uplink to %s...%s ' "$DG" "$HOST" "$NC"
rc=0
http_code="$(curl -sSL -A "$UA" --netrc-file "$netrc" \
    --connect-timeout "$CONNECT_TIMEOUT" --max-time "$MAX_TIME" \
    --retry 2 --retry-delay 1 --retry-connrefused \
    -o "$payload" -w '%{http_code}' "$URL" 2>"$errfile")" || rc=$?

if (( rc != 0 )); then
    printf '%sFAILED%s\n' "$R" "$NC"
    detail="$(tr -d '\r' < "$errfile" | head -n1)"
    die "Could not reach ${HOST} (curl exit ${rc}): ${detail:-unknown error}"
fi
if [[ "$http_code" != "200" ]]; then
    printf '%sFAILED%s\n' "$R" "$NC"
    die "Host answered HTTP ${http_code} (check credentials / access)."
fi
if [[ ! -s "$payload" ]]; then
    printf '%sFAILED%s\n' "$R" "$NC"
    die "Host returned an empty payload."
fi
if head -c 512 "$payload" | grep -qi '<html'; then
    printf '%sFAILED%s\n' "$R" "$NC"
    die "Host returned a web page instead of a script."
fi

size="$(wc -c < "$payload" | tr -d ' ')"
printf '%sCONNECTED%s\n' "$G" "$NC"
printf ' %s└─ Payload received%s  %s%s bytes (HTTP 200)%s\n' "$DG" "$NC" "$G" "$size" "$NC"

# ---------- [3/3] Launch ----------
step "3/3" "LAUNCH"
printf '%s%s%s\n' "$DG" "$(rep '─' $(( cols < 78 ? cols : 78 )))" "$NC"
printf ' %s★ UPLINK ESTABLISHED - LAUNCHING GOATED INSTALLER ★%s\n\n' "$P" "$NC"

run_payload() {
    # When piped (curl | bash) stdin is the script itself, so give the
    # payload the real terminal for any prompts.
    if [[ ! -t 0 ]] && { : < /dev/tty; } 2>/dev/null; then
        bash "$payload" < /dev/tty
    else
        bash "$payload"
    fi
}

rc=0
run_payload || rc=$?

echo
if (( rc == 0 )); then
    printf ' %s✓ GOATED Ptero Installer finished successfully.%s\n\n' "$G" "$NC"
else
    printf ' %s[!] Installer payload exited with code %s.%s\n\n' "$R" "$rc" "$NC"
    exit "$rc"
fi
