#!/usr/bin/env bash
# Wings Manager - cautious Pterodactyl Wings helper for Ubuntu 25.04+
# Supports Pterodactyl Panel 1.x Application API. API paths are also used by newer panels,
# but payload/permission compatibility must be verified against the installed Panel version.
set -Eeuo pipefail
umask 077

APP="Wings Manager"
STATE_DIR="/etc/wings-manager"
STATE_FILE="$STATE_DIR/settings"
CONFIG="/etc/pterodactyl/config.yml"
BACKUP_DIR="/var/backups/wings-manager"
API_BASE=""
API_KEY=""

red(){ printf '\033[31m%s\033[0m\n' "$*"; }
green(){ printf '\033[32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }
blue(){ printf '\033[36m%s\033[0m\n' "$*"; }
die(){ red "ERROR: $*"; exit 1; }
need_root(){ [[ "${EUID}" -eq 0 ]] || die "Run as root: sudo bash wings-manager.sh"; }
pause(){ read -r -p "Press Enter to continue... " _; }
clean_url(){ printf '%s' "$1" | sed -E 's#/*$##'; }

install_deps(){
  need_root
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y curl jq python3 python3-yaml ca-certificates
  green "Dependencies installed."
}

load_settings(){
  if [[ -f "$STATE_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE_FILE"
    API_BASE="${SAVED_API_BASE:-}"
    API_KEY="${SAVED_API_KEY:-}"
  fi
}

save_settings(){
  install -d -m 700 "$STATE_DIR"
  {
    printf 'SAVED_API_BASE=%q\n' "$API_BASE"
    printf 'SAVED_API_KEY=%q\n' "$API_KEY"
  } > "$STATE_FILE"
  chmod 600 "$STATE_FILE"
  green "Panel connection saved in $STATE_FILE (root-only)."
}

api_request(){
  local method="$1" path="$2" body="${3:-}" tmp code
  tmp="$(mktemp)"
  if [[ -n "$body" ]]; then
    code="$(curl -sS --connect-timeout 10 --max-time 45 -o "$tmp" -w '%{http_code}' \
      -X "$method" "$API_BASE/api/application$path" \
      -H "Authorization: Bearer $API_KEY" \
      -H "Accept: application/vnd.pterodactyl.v1+json" \
      -H "Content-Type: application/json" \
      --data "$body" || true)"
  else
    code="$(curl -sS --connect-timeout 10 --max-time 45 -o "$tmp" -w '%{http_code}' \
      -X "$method" "$API_BASE/api/application$path" \
      -H "Authorization: Bearer $API_KEY" \
      -H "Accept: application/vnd.pterodactyl.v1+json" || true)"
  fi
  if [[ "$code" != 2* ]]; then
    red "Panel API returned HTTP ${code:-unknown} for ${method} ${path}"
    jq . "$tmp" 2>/dev/null || cat "$tmp"
    rm -f "$tmp"
    return 1
  fi
  cat "$tmp"
  rm -f "$tmp"
}

connect_panel(){
  need_root
  command -v curl >/dev/null || install_deps
  echo
  read -r -p "Panel base URL (e.g. https://panel.example.com): " API_BASE
  API_BASE="$(clean_url "$API_BASE")"
  [[ "$API_BASE" =~ ^https?://[^/]+$ ]] || die "Enter a valid Panel URL without /api."
  read -r -s -p "Application API key (input hidden): " API_KEY; echo
  [[ -n "$API_KEY" ]] || die "API key cannot be empty."
  blue "Testing Application API..."
  api_request GET "/nodes?per_page=1" >/dev/null || die "Could not authenticate. Check URL, key permissions, and Panel reachability."
  save_settings
  green "Panel API connection works."
}

require_api(){
  [[ -n "$API_BASE" && -n "$API_KEY" ]] || die "Connect to your Panel first (menu option 2)."
}

list_nodes(){
  require_api
  local data
  data="$(api_request GET "/nodes?per_page=100")" || return 1
  echo "$data" | jq -r '.data[]?.attributes | "ID: \(.id) | \(.name) | \(.scheme)://\(.fqdn):\(.daemon_listen) | SFTP: \(.daemon_sftp)"'
  [[ "$(echo "$data" | jq '.data | length')" -gt 0 ]] || yellow "No nodes returned."
}

list_locations(){
  require_api
  api_request GET "/locations?per_page=100" | jq -r '.data[]?.attributes | "ID: \(.id) | \(.short) | \(.long)"'
}

create_node(){
  require_api
  echo
  blue "Available locations:"
  list_locations
  echo
  read -r -p "Location ID: " loc
  [[ "$loc" =~ ^[0-9]+$ ]] || die "Location ID must be numeric."
  read -r -p "Node name: " name
  read -r -p "Node FQDN (e.g. node1.example.com): " fqdn
  read -r -p "Connection type [1=Direct HTTP, 2=Cloudflare Tunnel HTTPS]: " mode
  read -r -p "RAM in MB: " ram
  read -r -p "Disk in MB: " disk
  read -r -p "SFTP port [2022]: " sftp; sftp="${sftp:-2022}"
  read -r -p "Wings local listen port [8080]: " localport; localport="${localport:-8080}"

  [[ -n "$name" && "$fqdn" =~ ^[A-Za-z0-9.-]+$ ]] || die "Invalid node name or FQDN."
  [[ "$ram" =~ ^[0-9]+$ && "$disk" =~ ^[0-9]+$ && "$sftp" =~ ^[0-9]+$ && "$localport" =~ ^[0-9]+$ ]] || die "RAM, disk, and ports must be numeric."

  local scheme behind daemon_port payload result node_id
  if [[ "$mode" == "2" ]]; then
    scheme="https"; behind="true"; daemon_port="443"
    yellow "Tunnel mode: Panel reaches https://${fqdn}:443; tunnel origin must forward HTTP to 127.0.0.1:${localport}."
  else
    scheme="http"; behind="false"; daemon_port="$localport"
    yellow "Direct mode requires the FQDN and daemon port to be reachable from the Panel."
  fi

  payload="$(jq -n \
    --arg name "$name" --arg fqdn "$fqdn" --arg scheme "$scheme" \
    --argjson location_id "$loc" --argjson memory "$ram" --argjson disk "$disk" \
    --argjson daemon_sftp "$sftp" --argjson daemon_listen "$daemon_port" \
    --argjson behind_proxy "$behind" \
    '{name:$name, location_id:$location_id, fqdn:$fqdn, scheme:$scheme,
      behind_proxy:$behind_proxy, memory:$memory, memory_overallocate:0,
      disk:$disk, disk_overallocate:0, daemon_listen:$daemon_listen,
      daemon_sftp:$daemon_sftp, daemon_base:"/var/lib/pterodactyl/volumes",
      upload_size:100, maintenance_mode:false}')"

  echo
  yellow "Review: ${name} | ${scheme}://${fqdn}:${daemon_port} | RAM ${ram} MB | Disk ${disk} MB"
  read -r -p "Create this node in the Panel? [y/N]: " confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || { yellow "Cancelled."; return; }

  result="$(api_request POST "/nodes" "$payload")" || return 1
  node_id="$(echo "$result" | jq -r '.attributes.id // .data.attributes.id // empty')"
  [[ "$node_id" =~ ^[0-9]+$ ]] || { echo "$result" | jq .; die "Node created but could not read its ID from the response."; }
  green "Created Panel node ID ${node_id}."

  read -r -p "Fetch its generated Wings config onto THIS VPS now? [y/N]: " fetch
  if [[ "$fetch" =~ ^[Yy]$ ]]; then
    install_deps
    fetch_config "$node_id" "$localport" "$mode"
  else
    yellow "Node exists in the Panel. Fetch its Configuration tab config onto the target VPS before starting Wings."
  fi
}

fetch_config(){
  require_api
  local id="$1" localport="${2:-8080}" mode="${3:-1}" json tmp
  need_root
  install_deps
  install -d -m 755 /etc/pterodactyl "$BACKUP_DIR"
  if [[ -f "$CONFIG" ]]; then
    cp -a "$CONFIG" "$BACKUP_DIR/config.yml.$(date +%Y%m%d-%H%M%S).bak"
    yellow "Existing config backed up."
  fi
  json="$(api_request GET "/nodes/${id}/configuration")" || return 1
  tmp="$(mktemp)"
  printf '%s' "$json" > "$tmp"
  if [[ "$mode" == "2" ]]; then
    # Public Panel connection is HTTPS via Cloudflare; local Wings origin stays plain HTTP.
    python3 - "$tmp" "$CONFIG" "$localport" <<'PY'
import json, sys, yaml
src, dst, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(src, encoding="utf-8") as f: data = json.load(f)
data.setdefault("api", {})
data["api"]["host"] = "0.0.0.0"
data["api"]["port"] = port
data["api"]["ssl"] = {"enabled": False}
with open(dst, "w", encoding="utf-8") as f:
    yaml.safe_dump(data, f, sort_keys=False, default_flow_style=False)
PY
  else
    python3 - "$tmp" "$CONFIG" <<'PY'
import json, sys, yaml
with open(sys.argv[1], encoding="utf-8") as f: data=json.load(f)
with open(sys.argv[2], "w", encoding="utf-8") as f:
    yaml.safe_dump(data, f, sort_keys=False, default_flow_style=False)
PY
  fi
  rm -f "$tmp"
  chmod 600 "$CONFIG"
  green "Wings config written to $CONFIG."
  yellow "This file contains node credentials. Do not share it or paste it into chat."
  read -r -p "Restart Wings now? [y/N]: " restart
  if [[ "$restart" =~ ^[Yy]$ ]]; then
    systemctl enable wings >/dev/null 2>&1 || true
    systemctl restart wings
    systemctl --no-pager --full status wings || true
  fi
}

diagnostics(){
  need_root
  echo "=== OS ==="; . /etc/os-release 2>/dev/null || true; echo "${PRETTY_NAME:-unknown}"
  echo; echo "=== Wings binary ==="; command -v wings || true; wings --version 2>&1 | head -n 2 || true
  echo; echo "=== Service ==="; systemctl --no-pager --full status wings 2>&1 | head -n 18 || true
  echo; echo "=== Listener ports ==="; ss -ltnup 2>/dev/null | grep -E ':(8080|443|2022)\b' || true
  echo; echo "=== Docker ==="; systemctl is-active docker 2>/dev/null || true; docker info --format '{{.ServerVersion}}' 2>/dev/null || true
  echo; echo "=== Cloudflared ==="; systemctl is-active cloudflared 2>/dev/null || true
  echo; echo "=== Tailscale ==="; tailscale status 2>&1 | head -n 8 || true
  echo; echo "=== Recent Wings journal ==="; journalctl -u wings -n 35 --no-pager 2>&1 || true
  if [[ -f /var/log/pterodactyl/wings.log ]]; then
    echo; echo "=== Wings application log ==="; tail -n 35 /var/log/pterodactyl/wings.log || true
  fi
}

repair_safe(){
  need_root
  yellow "This performs only low-risk checks/recovery; it does not rewrite your node credentials."
  systemctl stop wings 2>/dev/null || true
  if [[ -f "$CONFIG" ]]; then
    python3 - "$CONFIG" <<'PY'
import sys, yaml
p=sys.argv[1]
with open(p, encoding="utf-8") as f: d=yaml.safe_load(f)
if not isinstance(d, dict): raise SystemExit("Config is not a YAML mapping.")
for k in ("uuid","token_id","token","api","system","remote"):
    if k not in d: raise SystemExit(f"Missing required config key: {k}")
print("YAML parses and required top-level keys exist.")
PY
  else
    red "Missing $CONFIG"
    return 1
  fi
  systemctl reset-failed wings || true
  systemctl restart docker || true
  systemctl enable wings >/dev/null 2>&1 || true
  systemctl restart wings || true
  sleep 2
  systemctl --no-pager --full status wings || true
  yellow "If Wings still fails, choose Diagnostics and inspect the first Wings ERROR/FATAL line."
}

backup_restore(){
  need_root
  install -d -m 700 "$BACKUP_DIR"
  echo "1) Create backup"
  echo "2) List backups"
  echo "3) Restore a backup"
  read -r -p "Choice: " c
  case "$c" in
    1)
      [[ -f "$CONFIG" ]] || die "No Wings config to back up."
      cp -a "$CONFIG" "$BACKUP_DIR/config.yml.$(date +%Y%m%d-%H%M%S).bak"
      green "Backup created in $BACKUP_DIR"
      ;;
    2) ls -lh "$BACKUP_DIR" ;;
    3)
      ls -1 "$BACKUP_DIR"/config.yml.*.bak 2>/dev/null || die "No backups found."
      read -r -p "Full backup path to restore: " f
      [[ -f "$f" && "$f" == "$BACKUP_DIR/"* ]] || die "Choose a backup from $BACKUP_DIR."
      cp -a "$f" "$CONFIG"
      chmod 600 "$CONFIG"
      systemctl restart wings || true
      ;;
    *) yellow "Cancelled." ;;
  esac
}

main_menu(){
  need_root
  load_settings
  while true; do
    clear 2>/dev/null || true
    blue "╔══════════════════════════════════════════════════════╗"
    blue "║                 WINGS MANAGER v1.0                   ║"
    blue "╠══════════════════════════════════════════════════════╣"
    printf "║ Panel: %-46s ║\n" "${API_BASE:-Not connected}"
    blue "╠══════════════════════════════════════════════════════╣"
    echo "  1) Install/check dependencies"
    echo "  2) Connect to Pterodactyl Panel API"
    echo "  3) List nodes"
    echo "  4) Create node + optionally install its config"
    echo "  5) Fetch/reinstall config for an existing node"
    echo "  6) Wings diagnostics"
    echo "  7) Safe repair/restart"
    echo "  8) Backup/restore Wings config"
    echo "  9) Restart Wings"
    echo "  0) Exit"
    echo
    read -r -p "Select: " choice
    case "$choice" in
      1) install_deps; pause ;;
      2) connect_panel; pause ;;
      3) list_nodes; pause ;;
      4) create_node; pause ;;
      5)
        require_api
        list_nodes
        read -r -p "Node ID: " id
        read -r -p "Local Wings port [8080]: " lp; lp="${lp:-8080}"
        read -r -p "Connection mode [1=Direct, 2=Cloudflare Tunnel]: " m
        fetch_config "$id" "$lp" "$m"; pause ;;
      6) diagnostics; pause ;;
      7) repair_safe; pause ;;
      8) backup_restore; pause ;;
      9) systemctl restart wings; systemctl --no-pager --full status wings; pause ;;
      0) exit 0 ;;
      *) yellow "Invalid option."; sleep 1 ;;
    esac
  done
}

main_menu "$@"
