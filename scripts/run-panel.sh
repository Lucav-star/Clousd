#!/usr/bin/env bash
set -Eeuo pipefail

DATA_DIR="${DATA_DIR:-/data}"
PANEL_DIR="${DATA_DIR}/fianpanel"
CONFIG_DIR="${DATA_DIR}/config"
PANEL_ENV_FILE="${CONFIG_DIR}/panel.env"
START_CMD_FILE="${CONFIG_DIR}/panel.start_cmd"

log() {
  echo "[panel-run] $*"
}

# Tunggu dengan tenang jika panel belum berhasil terinstal (agar gateway & SSH tetap hidup tanpa crash-loop CPU)
if [[ ! -f "${START_CMD_FILE}" ]] || [[ ! -d "${PANEL_DIR}" ]]; then
  log "F-IaNpanel belum siap dijalankan. Menunggu perbaikan konfigurasi/redeploy (SSH & /health tetap aktif)..."
  exec sleep infinity
fi

# Muat environment panel secara aman tanpa mencetak nilai secret
if [[ -f "${PANEL_ENV_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${PANEL_ENV_FILE}"
  set +a
fi

export PORT="${PANEL_INTERNAL_PORT:-3000}"
START_CMD="$(cat "${START_CMD_FILE}")"

cd "${PANEL_DIR}"
log "Menjalankan F-IaNpanel pada port internal ${PORT}..."
exec bash -c "exec ${START_CMD}"
