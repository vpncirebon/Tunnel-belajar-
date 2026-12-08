# vpn-tunnel

Installer menu interaktif untuk **SSH Tunnel** dan **Xray (VLESS)** di VPS Ubuntu/Debian.

## Fitur

- **SSH Tunnel**: tambah, hapus, dan daftar user khusus tunnel (tanpa akses shell)
- **Xray VLESS + Reality**: tanpa domain
- **Xray VLESS + TLS**: pakai domain, sertifikat Let's Encrypt diperbarui otomatis
- Multi-user Xray: tambah, hapus, dan daftar user beserta link `vless://`
- Update Xray ke versi terbaru dari menu

## Instalasi

Jalankan sebagai root di VPS:

```bash
bash <(curl -Ls https://raw.githubusercontent.com/vpncirebon/vpn-tunnel/main/tunnel.sh)
```

Ganti `USERNAME` dengan nama akun GitHub kamu.

Atau unduh dulu, lalu jalankan:

```bash
curl -O https://raw.githubusercontent.com/vpncirebon/vpn-tunnel/main/tunnel.sh
bash tunnel.sh
```

## Kebutuhan

- VPS dengan Ubuntu 20.04+ atau Debian 11+
- Akses root
- Untuk mode TLS: domain dengan A record yang sudah mengarah ke IP VPS, dan port 80 terbuka saat penerbitan sertifikat

## Port yang perlu dibuka di firewall

| Layanan | Port |
|---------|------|
| SSH Tunnel | 22/tcp |
| Xray | 443/tcp |
| Sertifikat TLS (sementara) | 80/tcp |

Script membuka port otomatis hanya jika `ufw` aktif. Firewall dari penyedia VPS tetap harus dibuka manual.

## Cara pakai klien

**SSH Tunnel** (SOCKS5 di port lokal 1080):

```bash
ssh -N -D 1080 USER@IP_VPS
```

Agar menyambung ulang otomatis:

```bash
autossh -M 0 -N -D 1080 -o ServerAliveInterval=30 USER@IP_VPS
```

**Xray**: salin link `vless://...` dari menu, lalu impor ke aplikasi klien seperti v2rayNG (Android), Streisand atau V2Box (iOS), atau Nekoray (desktop).

## Update

- Script: jalankan ulang perintah instalasi di atas, otomatis memakai versi terbaru dari GitHub.
- Xray: menu **Xray → Update Xray ke versi terbaru**.

## Catatan keamanan

- Gunakan password SSH yang kuat, atau SSH key.
- Jangan membagikan link `vless://` secara publik, karena berisi kredensial akses.
- Jangan meng-commit `/usr/local/etc/xray/config.json` atau kunci pribadi ke repo.

## Catatan

Script belum diuji di semua lingkungan. Coba dulu di VPS baru sebelum dipakai di produksi.

Gunakan hanya di server milik sendiri dan patuhi hukum serta aturan penyedia layanan di wilayahmu.
