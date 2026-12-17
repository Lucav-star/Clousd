#!/usr/bin/env bash
set -Eeuo pipefail

APP_HOME="${APP_HOME:-/opt/vortexa}"
DATA_DIR="${DATA_DIR:-/data}"
export TZ="${TZ:-Asia/Jakarta}"
export LOGIN_USERNAME="${LOGIN_USERNAME:-vortexa}"
export SSH_PORT="${SSH_PORT:-2222}"
export PORT="${PORT:-8080}"
export PANEL_INTERNAL_PORT="${PANEL_INTERNAL_PORT:-3000}"

log() {
  echo "[startup $(date '+%Y-%m-%d %H:%M:%S %Z')] $*"
}

# Configure timezone cleanly
if [[ -f "/usr/share/zoneinfo/${TZ}" ]]; then
  ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime
  echo "${TZ}" > /etc/timezone
fi

log "=== Memulai VORTEXA CLOUD VPS (Ubuntu 24.04 LTS Container) ==="
log "Railway Service: ${RAILWAY_SERVICE_NAME:-local} | Environment: ${RAILWAY_ENVIRONMENT_NAME:-default} | TZ: ${TZ}"

# Step 1: Validasi environment variables (tidak pernah mencetak password/secret)
node "${APP_HOME}/config.js" --check-env

# Step 2 & 3: Cek Railway Volume & siapkan direktori persistent
bash "${APP_HOME}/scripts/setup-storage.sh"

# Step 4: Buat user non-root vortexa jika belum tersedia
bash "${APP_HOME}/scripts/setup-user.sh"

# Step 5 & 6: Konfigurasi OpenSSH Server & password authentication aman
bash "${APP_HOME}/scripts/setup-ssh.sh"

# Step 7, 8 & 9: Validasi dependency, clone & install F-IaNpanel (idempotent)
# Kegagalan instalasi panel dicatat jelas ke status.json dan log, tanpa mengklaim berhasil
if ! bash "${APP_HOME}/scripts/install-panel.sh"; then
  log "PERINGATAN: Instalasi F-IaNpanel belum berhasil. Cek log di atas atau endpoint /health."
fi

# Step 10, 11 & 12: Jalankan semua service dengan Supervisor (tanpa systemd)
SUPERVISOR_PID=""
cleanup() {
  log "Menerima sinyal shutdown, menghentikan service secara graceful..."
  if command -v supervisorctl >/dev/null 2>&1; then
    supervisorctl stop all >/dev/null 2>&1 || true
  fi
  if [[ -n "${SUPERVISOR_PID}" ]] && kill -0 "${SUPERVISOR_PID}" 2>/dev/null; then
    kill -TERM "${SUPERVISOR_PID}" 2>/dev/null || true
    wait "${SUPERVISOR_PID}" 2>/dev/null || true
  fi
  log "Shutdown selesai."
  exit 0
}
trap cleanup SIGTERM SIGINT

log "Menjalankan Supervisor (gateway/health, sshd, fianpanel)..."
/usr/bin/supervisord -n -c /etc/supervisor/supervisord.conf &
SUPERVISOR_PID=$!

wait "${SUPERVISOR_PID}"
