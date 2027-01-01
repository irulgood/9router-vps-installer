#!/usr/bin/env bash
set -euo pipefail

# ==========================================================
# 9Router VPS Installer (Docker + Swap)
# Pemakaian:
#   bash install-9router.sh              -> default: buka langsung http://IP_VPS:20128
#   bash install-9router.sh --clean-old  -> sekalian hentikan 9router lama (PM2/systemd)
#   bash install-9router.sh --local      -> aman: bind 127.0.0.1 (SSH tunnel / HTTPS proxy)
# ==========================================================

INSTALL_DIR="${HOME}/9router"
PORT="20128"
BIND_PUBLIC=1
CLEAN_OLD=0

for arg in "$@"; do
  case "$arg" in
    --public) BIND_PUBLIC=1 ;;
    --local) BIND_PUBLIC=0 ;;
    --clean-old) CLEAN_OLD=1 ;;
    -h|--help)
      echo "Pemakaian: bash $0 [--local] [--public] [--clean-old]"
      echo "  (default)    Buka port ${PORT} ke IP publik (http://IP_VPS:${PORT})"
      echo "  --local      Kunci port ${PORT} ke 127.0.0.1 (SSH tunnel / reverse proxy HTTPS)"
      echo "  --clean-old  Hentikan instalasi 9router lama (PM2/systemd/npm) sebelum install"
      exit 0
      ;;
    *)
      echo "Argumen tidak dikenal: $arg (gunakan --help)"
      exit 1
      ;;
  esac
done

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  SUDO="sudo"
fi

echo "========================================"
echo "  9Router VPS Installer (Docker + Swap) "
echo "========================================"

echo ""
echo "[1/7] Memeriksa RAM, swap, dan riwayat OOM kill..."
free -h || true

TOTAL_RAM_MB="$(free -m | awk '/^Mem:/ {print $2}')"
TOTAL_SWAP_MB="$(free -m | awk '/^Swap:/ {print $2}')"

if command -v dmesg >/dev/null 2>&1; then
  OOM_LOG="$($SUDO dmesg 2>/dev/null | grep -iE 'killed process|out of memory' | tail -n 5 || true)"
  if [ -n "${OOM_LOG}" ]; then
    echo "  [!] Terdeteksi riwayat OOM kill di VPS:"
    echo "${OOM_LOG}"
  fi
fi

echo ""
echo "[2/7] Mengecek konflik proses/port ${PORT}..."
if [ "$CLEAN_OLD" -eq 1 ]; then
  echo "  Membersihkan instalasi 9router lama (PM2/systemd)..."
  if command -v pm2 >/dev/null 2>&1; then
    pm2 delete 9router 2>/dev/null || true
    pm2 save 2>/dev/null || true
  fi
  $SUDO systemctl disable --now 9router 2>/dev/null || true
  ALREADY_DOCKER_CLEAN=0
  if command -v docker >/dev/null 2>&1; then
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx '9router' \
       || $SUDO docker ps --format '{{.Names}}' 2>/dev/null | grep -qx '9router'; then
      ALREADY_DOCKER_CLEAN=1
    fi
  fi
  if [ "$ALREADY_DOCKER_CLEAN" -eq 0 ] && command -v fuser >/dev/null 2>&1; then
    $SUDO fuser -k "${PORT}/tcp" 2>/dev/null || true
    sleep 1
  fi
fi

if command -v ss >/dev/null 2>&1 && ss -tln | grep -qE ":${PORT}[[:space:]]"; then
  ALREADY_DOCKER=0
  if command -v docker >/dev/null 2>&1; then
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx '9router' \
       || $SUDO docker ps --format '{{.Names}}' 2>/dev/null | grep -qx '9router'; then
      ALREADY_DOCKER=1
    fi
  fi
  if [ "$ALREADY_DOCKER" -eq 0 ]; then
    echo "  [!] PERINGATAN: Port ${PORT} masih dipakai proses lain:"
    $SUDO ss -tlnp | grep -E ":${PORT}[[:space:]]" || true
    echo "  Jalankan ulang dengan --clean-old atau matikan proses di atas terlebih dahulu."
    exit 1
  else
    echo "  [i] Port ${PORT} dipakai container Docker 9router (aman, lanjut update/recreate)."
  fi
else
  echo "  [OK] Port ${PORT} kosong."
fi

echo ""
echo "[3/7] Mengecek & menambahkan swap (anti OOM kill)..."
if [ "${TOTAL_SWAP_MB:-0}" -lt 512 ] && [ "${TOTAL_RAM_MB:-0}" -lt 3500 ]; then
  if [ ! -f /swapfile ]; then
    echo "  RAM ${TOTAL_RAM_MB} MB & swap kecil (${TOTAL_SWAP_MB} MB). Membuat swap 2 GB..."
    if ! (
      $SUDO fallocate -l 2G /swapfile 2>/dev/null || $SUDO dd if=/dev/zero of=/swapfile bs=1M count=2048 status=progress
    ); then
      echo "  [!] Gagal membuat /swapfile (ruang disk kurang atau dibatasi host)."
    else
      $SUDO chmod 600 /swapfile
      if $SUDO mkswap /swapfile && $SUDO swapon /swapfile; then
        grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' | $SUDO tee -a /etc/fstab >/dev/null
        $SUDO sysctl -w vm.swappiness=20 >/dev/null || true
        echo "  [OK] Swap 2 GB aktif."
      else
        echo "  [!] swapon tidak diizinkan oleh VPS (umum di LXC/OpenVZ). Lanjut tanpa swap baru."
        $SUDO rm -f /swapfile || true
      fi
    fi
  else
    echo "  [i] /swapfile sudah ada, melewati pembuatan swap."
  fi
else
  echo "  [OK] RAM/swap sudah memadai (${TOTAL_RAM_MB} MB RAM / ${TOTAL_SWAP_MB} MB swap)."
fi

echo ""
echo "[4/7] Memeriksa paket dasar & Docker..."
if ! command -v curl >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1; then
  $SUDO apt-get update -y
  $SUDO apt-get install -y curl openssl ca-certificates
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "  Menginstall Docker..."
  curl -fsSL https://get.docker.com | $SUDO sh
  $SUDO systemctl enable --now docker >/dev/null 2>&1 || true
fi

if docker info >/dev/null 2>&1; then
  DOCKER="docker"
else
  DOCKER="${SUDO:+$SUDO }docker"
fi

echo ""
echo "[5/7] Menyiapkan konfigurasi di ${INSTALL_DIR}..."
mkdir -p "${INSTALL_DIR}"

if [ ! -f "${INSTALL_DIR}/.env" ]; then
  INIT_PW="$(openssl rand -base64 18)"
  JWT_SEC="$(openssl rand -hex 32)"
  cat <<EOF > "${INSTALL_DIR}/.env"
INITIAL_PASSWORD=${INIT_PW}
JWT_SECRET=${JWT_SEC}
EOF
  chmod 600 "${INSTALL_DIR}/.env"
  echo "  [OK] File .env baru dibuat."
else
  echo "  [i] File .env sudah ada, tidak ditimpa."
fi

if [ "$BIND_PUBLIC" -eq 1 ]; then
  PORT_MAPPING="\"${PORT}:20128\""
else
  PORT_MAPPING="\"127.0.0.1:${PORT}:20128\""
fi

cat <<EOF > "${INSTALL_DIR}/docker-compose.yml"
services:
  9router:
    image: decolua/9router:latest
    container_name: 9router
    restart: always
    ports:
      - ${PORT_MAPPING}
    volumes:
      - 9router-data:/app/data
    env_file:
      - .env
    environment:
      DATA_DIR: /app/data
      PORT: "20128"
      HOSTNAME: "0.0.0.0"
      NODE_ENV: production
EOF

if [ "${TOTAL_RAM_MB:-0}" -gt 0 ] && [ "${TOTAL_RAM_MB}" -le 1200 ]; then
  echo '      NODE_OPTIONS: "--max-old-space-size=640"' >> "${INSTALL_DIR}/docker-compose.yml"
elif [ "${TOTAL_RAM_MB:-0}" -gt 1200 ] && [ "${TOTAL_RAM_MB}" -le 2500 ]; then
  echo '      NODE_OPTIONS: "--max-old-space-size=1024"' >> "${INSTALL_DIR}/docker-compose.yml"
fi

cat <<'EOF' >> "${INSTALL_DIR}/docker-compose.yml"
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"

volumes:
  9router-data:
    name: 9router-data
EOF

# Buka firewall (UFW / firewalld) jika aktif dan mode publik
if [ "$BIND_PUBLIC" -eq 1 ]; then
  if command -v ufw >/dev/null 2>&1 && $SUDO ufw status 2>/dev/null | grep -qi "Status: active"; then
    $SUDO ufw allow "${PORT}/tcp" >/dev/null || true
    echo "  [OK] Port ${PORT}/tcp dibuka di UFW."
  fi
  if command -v firewall-cmd >/dev/null 2>&1 && $SUDO firewall-cmd --state >/dev/null 2>&1; then
    $SUDO firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null 2>&1 || true
    $SUDO firewall-cmd --reload >/dev/null 2>&1 || true
    echo "  [OK] Port ${PORT}/tcp dibuka di firewalld."
  fi
fi

echo ""
echo "[6/7] Menarik image & menjalankan 9Router..."
$DOCKER compose -f "${INSTALL_DIR}/docker-compose.yml" pull
$DOCKER compose -f "${INSTALL_DIR}/docker-compose.yml" up -d

echo ""
echo "[7/7] Memeriksa status layanan..."
sleep 5
$DOCKER compose -f "${INSTALL_DIR}/docker-compose.yml" ps

if curl -fsS "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1; then
  echo "  [OK] 9Router aktif dan merespons di port ${PORT}!"
else
  echo "  [i] /api/health belum merespons (container mungkin masih booting)."
  echo "      Cek log: ${DOCKER} logs -f 9router"
fi

PUBLIC_IP="$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null \
  || curl -4fsS --max-time 5 https://ifconfig.me 2>/dev/null \
  || hostname -I 2>/dev/null | awk '{print $1}' \
  || true)"
if [ -z "${PUBLIC_IP}" ]; then
  PUBLIC_IP="<IP_VPS>"
fi

echo ""
echo "========================================"
echo "  SELESAI!"
echo "========================================"
echo "PENTING: Jangan jalankan perintah '9router' npm lagi di terminal"
echo "         agar tidak bentrok port ${PORT} dengan Docker."
echo ""
echo "Folder config   : ${INSTALL_DIR}"
echo "Lihat password  : grep INITIAL_PASSWORD ${INSTALL_DIR}/.env"
echo "Cek log         : ${DOCKER} logs -f 9router"
echo "Update 9Router  : ${DOCKER} compose -f ${INSTALL_DIR}/docker-compose.yml pull && ${DOCKER} compose -f ${INSTALL_DIR}/docker-compose.yml up -d"
echo ""
if [ "$BIND_PUBLIC" -eq 1 ]; then
  echo "Akses Dashboard : http://${PUBLIC_IP}:${PORT}"
  echo "Catatan keamanan: Segera ganti password setelah login. Buka port ${PORT}"
  echo "                  di firewall panel provider jika belum bisa dibuka."
else
  echo "Akses via SSH tunnel (dari komputer lokal):"
  echo "  ssh -L ${PORT}:127.0.0.1:${PORT} <user>@${PUBLIC_IP}"
  echo "Lalu buka: http://localhost:${PORT}"
fi
echo "========================================"
