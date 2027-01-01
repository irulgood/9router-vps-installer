# 9Router VPS Installer (Docker + Swap)

Script installer otomatis untuk menjalankan [9Router](https://github.com/decolua/9router) di VPS Linux (Ubuntu/Debian) menggunakan Docker Compose.

## Fitur
- Mengecek riwayat **OOM kill** & otomatis menambahkan **swap 2 GB** pada VPS RAM kecil (< 3.5 GB).
- Mengatur batas heap `NODE_OPTIONS` otomatis untuk VPS RAM kecil (≤ 2.5 GB).
- Mendeteksi bentrok port `20128` dan opsi `--clean-old` untuk mematikan sisa instalasi 9Router lama (PM2/systemd).
- Menginstall Docker otomatis jika belum tersedia.
- Membuat `.env` acak (`INITIAL_PASSWORD` & `JWT_SECRET`) tanpa menimpa file `.env` lama saat update.
- Menggunakan image resmi `decolua/9router:latest` dengan `restart: always` dan rotasi log.
- Default langsung terbuka ke IP publik VPS (`http://IP_VPS:20128`) + deteksi IP otomatis & buka port `20128/tcp` di UFW/firewalld jika aktif.
- Opsi `--local` untuk mengunci port ke `127.0.0.1` (SSH tunnel / reverse proxy HTTPS).

## Cara Install (1 Perintah)

### 1. Akses langsung via IP VPS (`http://IP_VPS:20128`) — Default
```bash
curl -fsSL https://raw.githubusercontent.com/irulgood/9router-vps-installer/main/install-9router.sh | bash
```
Jika sebelumnya sudah ada instalasi 9Router lama (npm/PM2/systemd), tambahkan `--clean-old`:
```bash
curl -fsSL https://raw.githubusercontent.com/irulgood/9router-vps-installer/main/install-9router.sh | bash -s -- --clean-old
```

### 2. Mode aman (SSH Tunnel / Reverse Proxy HTTPS)
Port hanya di-bind ke `127.0.0.1:20128`:
```bash
curl -fsSL https://raw.githubusercontent.com/irulgood/9router-vps-installer/main/install-9router.sh | bash -s -- --local
```
Lalu akses dari komputer lokal via SSH tunnel:
```bash
ssh -L 20128:127.0.0.1:20128 <user>@<IP_VPS>
```
Buka `http://localhost:20128`.

### 3. Download dulu (disarankan untuk user non-root dengan `sudo`)
```bash
curl -fsSLO https://raw.githubusercontent.com/irulgood/9router-vps-installer/main/install-9router.sh
chmod +x install-9router.sh
bash install-9router.sh --clean-old
```

## Perintah Penting Setelah Install
- Lihat password login awal:
  ```bash
  grep INITIAL_PASSWORD ~/9router/.env
  ```
- Cek log 9Router:
  ```bash
  docker logs -f 9router
  ```
- Update ke versi terbaru:
  ```bash
  docker compose -f ~/9router/docker-compose.yml pull && docker compose -f ~/9router/docker-compose.yml up -d
  ```

## Catatan Penting
- **Jangan** menjalankan perintah `9router` (npm) lagi di terminal jika sudah memakai Docker agar tidak terjadi error `EADDRINUSE` di port `20128`.
- Karena default membuka akses publik via HTTP (`http://IP_VPS:20128`), segera **ganti password dashboard** setelah login pertama dan pastikan port TCP `20128` dibuka di firewall panel VPS provider jika belum bisa diakses.
- Untuk penggunaan jangka panjang yang lebih aman, disarankan memakai domain + HTTPS (Caddy/Nginx) dengan opsi `--local` (`127.0.0.1`).
