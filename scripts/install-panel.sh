#!/usr/bin/env bash
set -Eeuo pipefail

APP_HOME="${APP_HOME:-/opt/vortexa}"
DATA_DIR="${DATA_DIR:-/data}"
PANEL_DIR="${DATA_DIR}/fianpanel"
PANEL_DATA_DIR="${DATA_DIR}/panel-data"
CONFIG_DIR="${DATA_DIR}/config"
PANEL_ENV_FILE="${CONFIG_DIR}/panel.env"
STATUS_FILE="${CONFIG_DIR}/status.json"
STATE_FILE="${CONFIG_DIR}/panel.install_state"
START_CMD_FILE="${CONFIG_DIR}/panel.start_cmd"

PANEL_REPO_URL="${PANEL_REPO_URL:-https://github.com/Lucav-star/F-IaNpanel.git}"
PANEL_BRANCH="${PANEL_BRANCH:-main}"
PANEL_INTERNAL_PORT="${PANEL_INTERNAL_PORT:-3000}"

log() {
  echo "[panel-install] $*"
}

set_status() {
  local installed="$1"
  local state="$2"
  local msg="$3"
  node -e '
const fs = require("fs");
const p = process.argv[1];
let data = {};
try { data = JSON.parse(fs.readFileSync(p, "utf8")); } catch (_) {}
data.panel_installed = process.argv[2] === "true";
data.panel_status = process.argv[3];
data.panel_message = process.argv[4];
data.updated_at = new Date().toISOString();
fs.writeFileSync(p, JSON.stringify(data, null, 2), { mode: 0o600 });
' "${STATUS_FILE}" "${installed}" "${state}" "${msg}"
}

# Build clone URL (support optional GITHUB_TOKEN if repository is private; never print token)
CLONE_URL="${PANEL_REPO_URL}"
if [[ -n "${GITHUB_TOKEN:-}" ]] && [[ "${PANEL_REPO_URL}" == https://github.com/* ]]; then
  CLONE_URL="https://x-access-token:${GITHUB_TOKEN}@${PANEL_REPO_URL#https://}"
fi

# 1. Clone atau update repository tanpa menghapus data persistent
if [[ ! -d "${PANEL_DIR}/.git" ]]; then
  # Jika direktori berisi file sisa namun bukan git repo, bersihkan hanya jika tidak ada marker data penting
  if [[ -n "$(ls -A "${PANEL_DIR}" 2>/dev/null || true)" ]]; then
    log "Membersihkan direktori ${PANEL_DIR} yang tidak valid (data di ${PANEL_DATA_DIR} tetap aman)..."
    rm -rf "${PANEL_DIR:?}/"* "${PANEL_DIR:?}/".[!.]* 2>/dev/null || true
  fi

  log "Mengunduh (clone) repositori F-IaNpanel dari ${PANEL_REPO_URL} (branch: ${PANEL_BRANCH})..."
  set_status "false" "cloning" "Mengunduh repositori F-IaNpanel..."

  if ! GIT_TERMINAL_PROMPT=0 git clone --depth 1 --branch "${PANEL_BRANCH}" "${CLONE_URL}" "${PANEL_DIR}"; then
    # Fallback tanpa --branch jika nama default branch berbeda (mis. master)
    if ! GIT_TERMINAL_PROMPT=0 git clone --depth 1 "${CLONE_URL}" "${PANEL_DIR}"; then
      MSG="Gagal meng-clone ${PANEL_REPO_URL}. Pastikan repository bersifat publik atau set GITHUB_TOKEN di Railway Variables."
      log "ERROR: ${MSG}"
      set_status "false" "error" "${MSG}"
      exit 1
    fi
  fi
else
  log "Repositori F-IaNpanel sudah tersedia di ${PANEL_DIR}."
  if [[ "${PANEL_AUTO_UPDATE:-false}" == "true" ]]; then
    log "PANEL_AUTO_UPDATE=true, mencoba git pull..."
    GIT_TERMINAL_PROMPT=0 git -C "${PANEL_DIR}" pull --ff-only || log "PERINGATAN: git pull dilewati/gagal, memakai versi saat ini."
  fi
fi

CURRENT_COMMIT="$(git -C "${PANEL_DIR}" rev-parse HEAD 2>/dev/null || echo 'unknown')"
PREV_COMMIT=""
if [[ -f "${STATE_FILE}" ]]; then
  PREV_COMMIT="$(cat "${STATE_FILE}" 2>/dev/null || true)"
fi

# 2. Inisialisasi & validasi secrets panel (tidak pernah mencetak nilai secret)
node "${APP_HOME}/config.js" --init-secrets

# Salin/tautkan .env ke direktori F-IaNpanel bila belum ada atau perlu disinkronkan
if [[ -f "${PANEL_ENV_FILE}" ]]; then
  ln -sf "${PANEL_ENV_FILE}" "${PANEL_DIR}/.env"
fi

# 3. Inspeksi struktur resmi repository (README, package.json, requirements.txt, script instalasi)
log "Memeriksa metode instalasi resmi di dalam ${PANEL_DIR}..."
ls -1 "${PANEL_DIR}" | head -n 30 || true

NEEDS_INSTALL=true
if [[ "${CURRENT_COMMIT}" == "${PREV_COMMIT}" ]] && [[ -f "${START_CMD_FILE}" ]]; then
  if [[ -d "${PANEL_DIR}/node_modules" ]] || [[ -d "${PANEL_DIR}/.venv" ]] || [[ -f "${PANEL_DIR}/requirements.txt" ]]; then
    NEEDS_INSTALL=false
    log "Instalasi valid untuk commit ${CURRENT_COMMIT:0:8}. Melewati instalasi ulang dependency."
  fi
fi

DETECTED_START=""

if [[ -f "${PANEL_DIR}/package.json" ]]; then
  log "Terdeteksi proyek Node.js (package.json)."
  if [[ "${NEEDS_INSTALL}" == "true" ]]; then
    set_status "false" "installing" "Menginstal dependency Node.js F-IaNpanel..."
    if [[ -f "${PANEL_DIR}/package-lock.json" ]]; then
      (cd "${PANEL_DIR}" && npm ci --omit=dev --no-audit --no-fund) || (cd "${PANEL_DIR}" && npm install --omit=dev --no-audit --no-fund)
    else
      (cd "${PANEL_DIR}" && npm install --omit=dev --no-audit --no-fund)
    fi
    # Jalankan build script hanya jika ada di package.json
    if node -e 'const p=require(process.argv[1]); process.exit(p.scripts && p.scripts.build ? 0 : 1)' "${PANEL_DIR}/package.json"; then
      log "Menjalankan npm run build..."
      (cd "${PANEL_DIR}" && npm run build)
    fi
  fi

  # Deteksi start command resmi dari package.json
  DETECTED_START="$(node -e '
const fs = require("fs");
const p = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (p.scripts && p.scripts.start) {
  console.log("npm start");
} else if (p.main && fs.existsSync(process.argv[2] + "/" + p.main)) {
  console.log("node " + p.main);
} else {
  for (const cand of ["index.js", "server.js", "app.js", "src/index.js", "src/server.js", "dist/index.js"]) {
    if (fs.existsSync(process.argv[2] + "/" + cand)) {
      console.log("node " + cand);
      break;
    }
  }
}
' "${PANEL_DIR}/package.json" "${PANEL_DIR}")"

elif [[ -f "${PANEL_DIR}/requirements.txt" ]]; then
  log "Terdeteksi proyek Python (requirements.txt)."
  if [[ "${NEEDS_INSTALL}" == "true" ]]; then
    set_status "false" "installing" "Menginstal dependency Python F-IaNpanel..."
    python3 -m venv "${PANEL_DIR}/.venv"
    "${PANEL_DIR}/.venv/bin/pip" install --no-cache-dir --upgrade pip
    "${PANEL_DIR}/.venv/bin/pip" install --no-cache-dir -r "${PANEL_DIR}/requirements.txt"
  fi
  for cand in app.py main.py server.py run.py manage.py; do
    if [[ -f "${PANEL_DIR}/${cand}" ]]; then
      DETECTED_START="${PANEL_DIR}/.venv/bin/python ${cand}"
      break
    fi
  done

elif [[ -f "${PANEL_DIR}/install.sh" ]]; then
  log "Terdeteksi script instalasi resmi install.sh. Periksa dokumentasi repo sebelum menjalankan perintah kustom."
  MSG="Repository menggunakan install.sh kustom. Pastikan kompatibel dengan container non-systemd; cek log dan set PANEL_START_CMD jika diperlukan."
  log "PERINGATAN: ${MSG}"
  set_status "false" "manual_review" "${MSG}"
  exit 1
else
  MSG="Tidak menemukan package.json, requirements.txt, atau install.sh yang dikenali di repositori F-IaNpanel."
  log "ERROR: ${MSG}"
  set_status "false" "error" "${MSG}"
  exit 1
fi

if [[ -n "${PANEL_START_CMD:-}" ]]; then
  DETECTED_START="${PANEL_START_CMD}"
  log "Menggunakan PANEL_START_CMD kustom dari Railway Variables."
fi

if [[ -z "${DETECTED_START}" ]]; then
  MSG="Dependency terpasang, tetapi perintah start F-IaNpanel tidak dapat dideteksi otomatis. Set PANEL_START_CMD di Railway Variables."
  log "ERROR: ${MSG}"
  set_status "false" "error" "${MSG}"
  exit 1
fi

echo "${DETECTED_START}" > "${START_CMD_FILE}"
echo "${CURRENT_COMMIT}" > "${STATE_FILE}"
chmod 0600 "${START_CMD_FILE}" "${STATE_FILE}"

# Opsional: berikan izin kepemilikan folder data ke user non-root jika diperlukan
chmod 0755 "${PANEL_DATA_DIR}"

set_status "true" "ready" "F-IaNpanel terinstal (commit ${CURRENT_COMMIT:0:8}) dan siap dijalankan di port internal ${PANEL_INTERNAL_PORT}."
log "Instalasi F-IaNpanel selesai (commit ${CURRENT_COMMIT:0:8}, command: ${DETECTED_START})."
