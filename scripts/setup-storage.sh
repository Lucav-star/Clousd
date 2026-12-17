#!/usr/bin/env bash
set -Eeuo pipefail

DATA_DIR="${DATA_DIR:-/data}"
LOGIN_USERNAME="${LOGIN_USERNAME:-vortexa}"
CONFIG_DIR="${DATA_DIR}/config"
STATUS_FILE="${CONFIG_DIR}/status.json"

log() {
  echo "[storage] $*"
}

VOLUME_MOUNTED=false
if mountpoint -q "${DATA_DIR}" 2>/dev/null; then
  VOLUME_MOUNTED=true
  log "Railway Volume terdeteksi ter-mount di ${DATA_DIR}."
elif [[ -n "${RAILWAY_VOLUME_MOUNT_PATH:-}" ]]; then
  log "PERINGATAN: RAILWAY_VOLUME_MOUNT_PATH=${RAILWAY_VOLUME_MOUNT_PATH} terdeteksi, tetapi ${DATA_DIR} belum menjadi mountpoint."
  log "Pastikan Railway Volume di-mount ke ${DATA_DIR} agar data tidak hilang saat restart/redeploy."
else
  log "INFO: ${DATA_DIR} bukan mountpoint volume (mode ephemeral/lokal). Data akan hilang saat container di-rebuild."
fi

# Buat struktur direktori persistent
mkdir -p \
  "${DATA_DIR}/home/${LOGIN_USERNAME}" \
  "${DATA_DIR}/apps" \
  "${DATA_DIR}/fianpanel" \
  "${DATA_DIR}/panel-data" \
  "${DATA_DIR}/config" \
  "${DATA_DIR}/ssh/host_keys" \
  "${DATA_DIR}/logs" \
  "${DATA_DIR}/tmp"

chmod 0700 "${CONFIG_DIR}" "${DATA_DIR}/ssh/host_keys"
chmod 0755 "${DATA_DIR}" "${DATA_DIR}/apps" "${DATA_DIR}/panel-data" "${DATA_DIR}/logs"

# Inisialisasi status.json jika belum ada atau perbarui flag volume_mounted
node -e '
const fs = require("fs");
const p = process.argv[1];
const mounted = process.argv[2] === "true";
let data = {};
try { data = JSON.parse(fs.readFileSync(p, "utf8")); } catch (_) {}
data.volume_mounted = mounted;
data.data_dir = process.argv[3];
data.updated_at = new Date().toISOString();
fs.writeFileSync(p, JSON.stringify(data, null, 2), { mode: 0o600 });
' "${STATUS_FILE}" "${VOLUME_MOUNTED}" "${DATA_DIR}"

log "Direktori persistent siap di ${DATA_DIR}."
