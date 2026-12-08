#!/bin/bash
# tunnel.sh v3 - Installer SSH Tunnel + Xray (VLESS Reality / TLS, multi-user)
# OS didukung: Ubuntu 24.04 LTS dan Debian 13 (jalankan sebagai root)
# Xray selalu dipasang dari rilis terbaru resmi (XTLS/Xray-install).
#
# Pakai langsung dari GitHub:
#   bash <(curl -Ls https://raw.githubusercontent.com/USERNAME/vpn-tunnel/main/tunnel.sh)

export DEBIAN_FRONTEND=noninteractive

[ "$EUID" -ne 0 ] && { echo "Jalankan sebagai root (sudo -i)."; exit 1; }

# ---------- Cek OS ----------
. /etc/os-release 2>/dev/null
OS_OK=0
[ "$ID" = "ubuntu" ] && [ "$VERSION_ID" = "24.04" ] && OS_OK=1
[ "$ID" = "debian" ] && [ "$VERSION_ID" = "13" ] && OS_OK=1
if [ "$OS_OK" -ne 1 ]; then
  echo "OS terdeteksi: ${PRETTY_NAME:-tidak diketahui}"
  echo "Script ini diuji untuk Ubuntu 24.04 dan Debian 13."
  read -rp "Tetap lanjut? (y/N) " J
  [ "$J" = "y" ] || exit 1
fi

# ---------- Paket dasar (Debian minimal sering belum punya curl) ----------
apt-get update -y >/dev/null 2>&1
apt-get install -y curl ca-certificates jq openssl >/dev/null 2>&1

IP=$(curl -s4 --max-time 8 ifconfig.me || curl -s4 --max-time 8 api.ipify.org)
XCONF=/usr/local/etc/xray/config.json
XENV=/usr/local/etc/xray/mode.env

buka_port() { command -v ufw >/dev/null && ufw status | grep -q "Status: active" && ufw allow "$1" >/dev/null; }
tunggu() { echo; read -rp "Tekan Enter untuk kembali..." _; }

# ================= SSH TUNNEL =================
pasang_ssh() {
  apt-get install -y openssh-server autossh
  systemctl enable --now ssh
  buka_port 22/tcp
  echo "OpenSSH aktif. Tambahkan user tunnel lewat menu."
}

ssh_tambah_user() {
  read -rp "Username tunnel: " U
  [ -z "$U" ] && return
  id "$U" &>/dev/null || useradd -m -s /usr/sbin/nologin "$U"
  passwd "$U"
  echo "User '$U' siap (hanya tunnel, tanpa shell)."
  echo "SOCKS5 : ssh -N -D 1080 $U@$IP"
  echo "Auto   : autossh -M 0 -N -D 1080 -o ServerAliveInterval=30 $U@$IP"
}

ssh_hapus_user() {
  read -rp "Username yang dihapus: " U
  [ -z "$U" ] && return
  userdel -r "$U" 2>/dev/null && echo "User '$U' dihapus." || echo "Gagal/tidak ada."
}

ssh_list_user() {
  echo "User tunnel (shell nologin):"
  awk -F: '$7=="/usr/sbin/nologin" && $3>=1000 {print "- "$1}' /etc/passwd
}

menu_ssh() {
  while true; do
    clear
    echo "======== SSH TUNNEL ========"
    echo "1) Pasang / aktifkan OpenSSH"
    echo "2) Tambah user"
    echo "3) Hapus user"
    echo "4) Daftar user"
    echo "0) Kembali"
    read -rp "Pilih: " S
    case $S in
      1) pasang_ssh; tunggu ;;
      2) ssh_tambah_user; tunggu ;;
      3) ssh_hapus_user; tunggu ;;
      4) ssh_list_user; tunggu ;;
      0) return ;;
    esac
  done
}

# ================= XRAY =================
xray_terpasang() { [ -f "$XCONF" ] && [ -f "$XENV" ]; }

pasang_inti_xray() {
  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
}

buat_link() {  # buat_link UUID NAMA
  . "$XENV"
  if [ "$MODE" = "reality" ]; then
    echo "vless://$1@$IP:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$SNI&fp=chrome&pbk=$PUB&sid=$SID&type=tcp#$2"
  else
    echo "vless://$1@$DOMAIN:443?encryption=none&flow=xtls-rprx-vision&security=tls&sni=$DOMAIN&fp=chrome&type=tcp#$2"
  fi
}

pasang_xray_reality() {
  pasang_inti_xray || return
  local UUID KEYS PRIV PUB SID SNI
  UUID=$(xray uuid)
  KEYS=$(xray x25519)
  PRIV=$(echo "$KEYS" | awk '/Private/{print $NF}')
  PUB=$(echo "$KEYS" | awk '/Public|Password/{print $NF}')
  SID=$(openssl rand -hex 8)
  SNI="www.microsoft.com"

  cat > "$XCONF" <<EOF
{
  "inbounds": [{
    "port": 443,
    "protocol": "vless",
    "settings": {
      "clients": [{"id": "$UUID", "email": "user1", "flow": "xtls-rprx-vision"}],
      "decryption": "none"
    },
    "streamSettings": {
      "network": "tcp",
      "security": "reality",
      "realitySettings": {
        "dest": "$SNI:443",
        "serverNames": ["$SNI"],
        "privateKey": "$PRIV",
        "shortIds": ["$SID"]
      }
    }
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF
  printf 'MODE=reality\nSNI=%s\nPUB=%s\nSID=%s\n' "$SNI" "$PUB" "$SID" > "$XENV"
  systemctl enable xray && systemctl restart xray
  buka_port 443/tcp
  echo; echo "=== Xray Reality siap ==="
  buat_link "$UUID" "user1"
}

pasang_xray_tls() {
  read -rp "Domain (A record harus mengarah ke $IP): " DOMAIN
  read -rp "Email Let's Encrypt: " EMAIL
  { [ -z "$DOMAIN" ] || [ -z "$EMAIL" ]; } && { echo "Domain/email kosong."; return; }

  RES=$(getent ahostsv4 "$DOMAIN" | awk '{print $1; exit}')
  if [ "$RES" != "$IP" ]; then
    echo "PERINGATAN: $DOMAIN me-resolve ke '${RES:-tidak ada}', bukan $IP."
    read -rp "Lanjut? (y/N) " J; [ "$J" = "y" ] || return
  fi

  pasang_inti_xray || return
  apt-get install -y certbot
  buka_port 80/tcp
  systemctl stop nginx apache2 2>/dev/null

  certbot certonly --standalone -d "$DOMAIN" -m "$EMAIL" --agree-tos --non-interactive \
    --deploy-hook "mkdir -p /usr/local/etc/xray/cert && cp \$RENEWED_LINEAGE/fullchain.pem /usr/local/etc/xray/cert/fullchain.pem && cp \$RENEWED_LINEAGE/privkey.pem /usr/local/etc/xray/cert/privkey.pem && chmod 644 /usr/local/etc/xray/cert/*.pem && systemctl restart xray || true" \
    || { echo "Gagal mendapat sertifikat. Cek DNS dan port 80."; return; }

  local UUID; UUID=$(xray uuid)
  cat > "$XCONF" <<EOF
{
  "inbounds": [{
    "port": 443,
    "protocol": "vless",
    "settings": {
      "clients": [{"id": "$UUID", "email": "user1", "flow": "xtls-rprx-vision"}],
      "decryption": "none"
    },
    "streamSettings": {
      "network": "tcp",
      "security": "tls",
      "tlsSettings": {
        "certificates": [{
          "certificateFile": "/usr/local/etc/xray/cert/fullchain.pem",
          "keyFile": "/usr/local/etc/xray/cert/privkey.pem"
        }]
      }
    }
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF
  printf 'MODE=tls\nDOMAIN=%s\n' "$DOMAIN" > "$XENV"
  systemctl enable xray && systemctl restart xray
  buka_port 443/tcp
  echo; echo "=== Xray TLS siap ==="
  buat_link "$UUID" "user1"
}

xray_tambah_user() {
  xray_terpasang || { echo "Xray belum dipasang."; return; }
  read -rp "Nama user baru: " N
  [ -z "$N" ] && return
  if jq -e --arg n "$N" '.inbounds[0].settings.clients[] | select(.email==$n)' "$XCONF" >/dev/null; then
    echo "User '$N' sudah ada."; return
  fi
  local UUID; UUID=$(xray uuid)
  jq --arg id "$UUID" --arg n "$N" \
    '.inbounds[0].settings.clients += [{"id":$id,"email":$n,"flow":"xtls-rprx-vision"}]' \
    "$XCONF" > /tmp/xray.json && mv /tmp/xray.json "$XCONF"
  systemctl restart xray
  echo "Link:"; buat_link "$UUID" "$N"
}

xray_hapus_user() {
  xray_terpasang || { echo "Xray belum dipasang."; return; }
  xray_list_user
  read -rp "Nama user yang dihapus: " N
  [ -z "$N" ] && return
  jq --arg n "$N" '.inbounds[0].settings.clients |= map(select(.email != $n))' \
    "$XCONF" > /tmp/xray.json && mv /tmp/xray.json "$XCONF"
  systemctl restart xray
  echo "User '$N' dihapus."
}

xray_list_user() {
  xray_terpasang || { echo "Xray belum dipasang."; return; }
  jq -r '.inbounds[0].settings.clients[] | "\(.email) \(.id)"' "$XCONF" | \
  while read -r N U; do echo "- $N"; echo "  $(buat_link "$U" "$N")"; done
}

xray_update() {
  pasang_inti_xray && systemctl restart xray
  xray version | head -1
}

xray_hapus() {
  read -rp "Hapus Xray dan konfigurasinya? (y/N) " J
  [ "$J" = "y" ] && bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ remove --purge
}

menu_xray() {
  while true; do
    clear
    echo "============ XRAY ============"
    if xray_terpasang; then . "$XENV"; echo "Status: terpasang ($MODE)"; else echo "Status: belum dipasang"; fi
    echo "1) Pasang VLESS + Reality (tanpa domain)"
    echo "2) Pasang VLESS + TLS (pakai domain)"
    echo "3) Tambah user"
    echo "4) Hapus user"
    echo "5) Daftar user + link"
    echo "6) Update Xray ke versi terbaru"
    echo "7) Uninstall Xray"
    echo "0) Kembali"
    read -rp "Pilih: " X
    case $X in
      1) pasang_xray_reality; tunggu ;;
      2) pasang_xray_tls; tunggu ;;
      3) xray_tambah_user; tunggu ;;
      4) xray_hapus_user; tunggu ;;
      5) xray_list_user; tunggu ;;
      6) xray_update; tunggu ;;
      7) xray_hapus; tunggu ;;
      0) return ;;
    esac
  done
}

# ================= MENU UTAMA =================
while true; do
  clear
  echo "=============================="
  echo "   SSH + XRAY TUNNEL INSTALLER"
  echo "   OS    : ${PRETTY_NAME}"
  echo "   IP    : $IP"
  echo "=============================="
  echo "1) SSH Tunnel"
  echo "2) Xray (Reality / TLS)"
  echo "0) Keluar"
  read -rp "Pilih: " P
  case $P in
    1) menu_ssh ;;
    2) menu_xray ;;
    0) exit 0 ;;
  esac
done
