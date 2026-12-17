#!/usr/bin/env bash
set -Eeuo pipefail

LOGIN_USERNAME="${LOGIN_USERNAME:-vortexa}"
DATA_DIR="${DATA_DIR:-/data}"
PERSISTENT_HOME="${DATA_DIR}/home/${LOGIN_USERNAME}"
SYSTEM_HOME="/home/${LOGIN_USERNAME}"

log() {
  echo "[user] $*"
}

if [[ ! "${LOGIN_USERNAME}" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || [[ "${LOGIN_USERNAME}" == "root" ]]; then
  echo "[user] ERROR: LOGIN_USERNAME tidak valid atau bernilai 'root'."
  exit 1
fi

# Pastikan direktori home persistent ada
mkdir -p "${PERSISTENT_HOME}"

# Buat user non-root jika belum tersedia
if ! id "${LOGIN_USERNAME}" >/dev/null 2>&1; then
  useradd -m -d "${SYSTEM_HOME}" -s /bin/bash "${LOGIN_USERNAME}"
  log "User non-root '${LOGIN_USERNAME}' berhasil dibuat."
else
  log "User '${LOGIN_USERNAME}' sudah ada."
fi

# Hubungkan /home/<user> ke persistent volume (/data/home/<user>) agar file pengguna bertahan
if [[ ! -L "${SYSTEM_HOME}" ]]; then
  if [[ -d "${SYSTEM_HOME}" ]]; then
    # Salin skeleton/dotfiles awal jika direktori persistent masih kosong
    if [[ -z "$(ls -A "${PERSISTENT_HOME}" 2>/dev/null || true)" ]]; then
      cp -a "${SYSTEM_HOME}/." "${PERSISTENT_HOME}/" 2>/dev/null || true
    fi
    rm -rf "${SYSTEM_HOME}"
  fi
  ln -s "${PERSISTENT_HOME}" "${SYSTEM_HOME}"
  log "Home directory ${SYSTEM_HOME} terhubung ke persistent volume ${PERSISTENT_HOME}."
fi

# Pastikan shell & kepemilikan direktori benar
usermod -s /bin/bash "${LOGIN_USERNAME}"
chown -R "${LOGIN_USERNAME}:${LOGIN_USERNAME}" "${PERSISTENT_HOME}" "${DATA_DIR}/apps"
chmod 0750 "${PERSISTENT_HOME}"

# Siapkan environment default yang rapi di .bashrc user
BASHRC="${PERSISTENT_HOME}/.bashrc"
if [[ -f "${BASHRC}" ]] && ! grep -q "VORTEXA_ENV_LOADED" "${BASHRC}"; then
  cat >> "${BASHRC}" <<'EOF'

# VORTEXA_ENV_LOADED
export TZ="${TZ:-Asia/Jakarta}"
export PATH="$HOME/.local/bin:$PATH"
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'
EOF
  chown "${LOGIN_USERNAME}:${LOGIN_USERNAME}" "${BASHRC}"
fi

# Atur password dari Railway Variables secara aman (SHA-512 hash melalui chpasswd stdin)
# Tidak pernah menggunakan password default atau mencetak password ke log
if [[ -n "${LOGIN_PASSWORD:-}" ]]; then
  printf '%s:%s\n' "${LOGIN_USERNAME}" "${LOGIN_PASSWORD}" | chpasswd -c SHA512
  log "Password autentikasi untuk user '${LOGIN_USERNAME}' berhasil diatur (hash SHA-512)."
else
  passwd -l "${LOGIN_USERNAME}" >/dev/null 2>&1 || true
  log "PERINGATAN: LOGIN_PASSWORD belum diset. Akun '${LOGIN_USERNAME}' dikunci sementara demi keamanan (tidak ada password default)."
fi
