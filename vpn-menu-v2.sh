#!/bin/bash
# Installer tunnel/VPN all-in-one v2
# SSH Tunnel, OpenVPN, Xray (Reality / TLS+domain, multi-user), 3x-ui
# Untuk Ubuntu/Debian. Jalankan sebagai root: bash vpn-menu-v2.sh

[ "$EUID" -ne 0 ] && { echo "Jalankan sebagai root."; exit 1; }

IP=$(curl -s4 ifconfig.me)
XCONF=/usr/local/etc/xray/config.json
XENV=/usr/local/etc/xray/mode.env

buka_port() {  # buka_port 443/tcp
  command -v ufw >/dev/null && ufw status | grep -q active && ufw allow "$1" >/dev/null
}
tunggu() { echo; read -rp "Tekan Enter untuk kembali ke menu..." _; }

# ================= 1. SSH Tunnel =================
pasang_ssh() {
  apt update && apt install -y openssh-server autossh
  read -rp "Username tunnel: " U
  [ -z "$U" ] && { echo "Username kosong."; return; }
  id "$U" &>/dev/null || useradd -m -s /usr/sbin/nologin "$U"
  passwd "$U"
  systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd
  buka_port 22/tcp
  echo
  echo "=== SSH Tunnel siap (user hanya bisa tunnel, tanpa shell) ==="
  echo "SOCKS5 lokal : ssh -N -D 1080 $U@$IP"
  echo "Auto-reconnect: autossh -M 0 -N -D 1080 -o ServerAliveInterval=30 $U@$IP"
}

# ================= 2. OpenVPN =================
pasang_openvpn() {
  apt update && apt install -y curl
  curl -fsSL -o /root/openvpn-install.sh \
    https://raw.githubusercontent.com/angristan/openvpn-install/master/openvpn-install.sh
  chmod +x /root/openvpn-install.sh
  /root/openvpn-install.sh
  buka_port 1194/udp
  echo "File .ovpn ada di /root. Jalankan /root/openvpn-install.sh lagi untuk tambah/hapus klien."
}

# ================= 3. Xray =================
xray_terpasang() { [ -f "$XCONF" ] && [ -f "$XENV" ]; }

pasang_inti_xray() {
  apt update && apt install -y curl jq openssl
  bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
}

# Cetak link klien untuk satu user
buat_link() {  # buat_link UUID NAMA
  # shellcheck disable=SC1090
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
  cat > "$XENV" <<EOF
MODE=reality
SNI=$SNI
PUB=$PUB
SID=$SID
EOF
  systemctl enable xray && systemctl restart xray
  buka_port 443/tcp
  echo
  echo "=== Xray VLESS + Reality siap ==="
  buat_link "$UUID" "user1"
}

pasang_xray_tls() {
  read -rp "Domain (A record harus sudah mengarah ke $IP): " DOMAIN
  read -rp "Email untuk Let's Encrypt: " EMAIL
  [ -z "$DOMAIN" ] || [ -z "$EMAIL" ] && { echo "Domain/email kosong."; return; }

  RES=$(getent hosts "$DOMAIN" | awk '{print $1}' | head -1)
  if [ "$RES" != "$IP" ]; then
    echo "PERINGATAN: $DOMAIN me-resolve ke '${RES:-tidak ada}', bukan $IP."
    read -rp "Lanjut juga? (y/N) " J; [ "$J" = "y" ] || return
  fi

  pasang_inti_xray || return
  apt install -y certbot
  buka_port 80/tcp
  systemctl stop nginx apache2 2>/dev/null

  # Hook: salin sertifikat ke folder yang bisa dibaca Xray (jalan juga saat renew otomatis)
  certbot certonly --standalone -d "$DOMAIN" -m "$EMAIL" --agree-tos --non-interactive \
    --deploy-hook "mkdir -p /usr/local/etc/xray/cert && cp \$RENEWED_LINEAGE/fullchain.pem /usr/local/etc/xray/cert/fullchain.pem && cp \$RENEWED_LINEAGE/privkey.pem /usr/local/etc/xray/cert/privkey.pem && chmod 644 /usr/local/etc/xray/cert/*.pem && systemctl restart xray || true" \
    || { echo "Gagal mendapat sertifikat. Cek DNS dan port 80."; return; }

  local UUID
  UUID=$(xray uuid)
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
  cat > "$XENV" <<EOF
MODE=tls
DOMAIN=$DOMAIN
EOF
  systemctl enable xray && systemctl restart xray
  buka_port 443/tcp
  echo
  echo "=== Xray VLESS + TLS siap (sertifikat diperbarui otomatis) ==="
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
  echo "User '$N' ditambahkan. Link:"
  buat_link "$UUID" "$N"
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
  echo "Daftar user:"
  jq -r '.inbounds[0].settings.clients[] | "\(.email) \(.id)"' "$XCONF" | \
  while read -r N U; do
    echo "- $N"
    echo "  $(buat_link "$U" "$N")"
  done
}

menu_xray() {
  while true; do
    clear
    echo "======== XRAY ========"
    xray_terpasang && { . "$XENV"; echo "Status: terpasang (mode: $MODE)"; } || echo "Status: belum dipasang"
    echo "1) Pasang VLESS + Reality (tanpa domain)"
    echo "2) Pasang VLESS + TLS (pakai domain)"
    echo "3) Tambah user"
    echo "4) Hapus user"
    echo "5) Daftar user + link"
    echo "0) Kembali"
    read -rp "Pilih: " X
    case $X in
      1) pasang_xray_reality; tunggu ;;
      2) pasang_xray_tls; tunggu ;;
      3) xray_tambah_user; tunggu ;;
      4) xray_hapus_user; tunggu ;;
      5) xray_list_user; tunggu ;;
      0) return ;;
    esac
  done
}

# ================= 4. 3x-ui =================
pasang_3xui() {
  apt update && apt install -y curl
  bash <(curl -Ls https://raw.githubusercontent.com/mhsanaei/3x-ui/master/install.sh)
  echo "Buka port panel yang tampil di atas pada firewall VPS."
}

# ================= 5. Uninstall =================
hapus_semua() {
  read -rp "Hapus Xray dan konfigurasinya? (y/N) " J
  [ "$J" = "y" ] && bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ remove --purge
  echo "OpenVPN: jalankan /root/openvpn-install.sh lalu pilih menu hapus."
  echo "3x-ui: jalankan 'x-ui' lalu pilih Uninstall."
}

# ================= Menu utama =================
while true; do
  clear
  echo "=============================="
  echo "   VPN / TUNNEL INSTALLER v2"
  echo "   IP server: $IP"
  echo "=============================="
  echo "1) SSH Tunnel"
  echo "2) OpenVPN"
  echo "3) Xray (Reality / TLS, multi-user)"
  echo "4) 3x-ui (panel web)"
  echo "5) Uninstall"
  echo "0) Keluar"
  echo "------------------------------"
  read -rp "Pilih: " P
  case $P in
    1) pasang_ssh; tunggu ;;
    2) pasang_openvpn; tunggu ;;
    3) menu_xray ;;
    4) pasang_3xui; tunggu ;;
    5) hapus_semua; tunggu ;;
    0) exit 0 ;;
    *) echo "Pilihan tidak valid."; sleep 1 ;;
  esac
done
