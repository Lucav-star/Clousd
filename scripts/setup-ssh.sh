#!/usr/bin/env bash
set -Eeuo pipefail

LOGIN_USERNAME="${LOGIN_USERNAME:-vortexa}"
SSH_PORT="${SSH_PORT:-2222}"
DATA_DIR="${DATA_DIR:-/data}"
HOST_KEY_DIR="${DATA_DIR}/ssh/host_keys"
STATUS_FILE="${DATA_DIR}/config/status.json"
SSHD_DROPIN="/etc/ssh/sshd_config.d/99-vortexa.conf"

log() {
  echo "[ssh] $*"
}

mkdir -p /run/sshd /etc/ssh/sshd_config.d "${HOST_KEY_DIR}"
chmod 0755 /run/sshd
chmod 0700 "${HOST_KEY_DIR}"

# Generate & persist SSH host keys on Railway Volume so Termius doesn't warn on restarts
for key_type in ed25519 rsa; do
  key_path="${HOST_KEY_DIR}/ssh_host_${key_type}_key"
  if [[ ! -f "${key_path}" ]]; then
    if [[ "${key_type}" == "rsa" ]]; then
      ssh-keygen -q -t rsa -b 3072 -N "" -f "${key_path}"
    else
      ssh-keygen -q -t ed25519 -N "" -f "${key_path}"
    fi
    chmod 0600 "${key_path}"
    chmod 0644 "${key_path}.pub"
    log "SSH host key (${key_type}) baru dibuat di persistent volume."
  fi
done

# Enable password auth ONLY if LOGIN_PASSWORD was explicitly provided
PASS_AUTH="no"
SSH_CONFIGURED="false"
if [[ -n "${LOGIN_PASSWORD:-}" ]]; then
  PASS_AUTH="yes"
  SSH_CONFIGURED="true"
else
  log "PERINGATAN: PasswordAuthentication dinonaktifkan karena LOGIN_PASSWORD kosong."
fi

cat > "${SSHD_DROPIN}" <<EOF
# VORTEXA CLOUD VPS OpenSSH Configuration
Port ${SSH_PORT}
ListenAddress 0.0.0.0

HostKey ${HOST_KEY_DIR}/ssh_host_ed25519_key
HostKey ${HOST_KEY_DIR}/ssh_host_rsa_key

# Keamanan autentikasi
PermitRootLogin no
PasswordAuthentication ${PASS_AUTH}
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PubkeyAuthentication yes
AllowUsers ${LOGIN_USERNAME}

# Stabilitas koneksi (Termius / NAT / Railway TCP Proxy)
UsePAM yes
X11Forwarding no
PrintMotd no
AcceptEnv LANG LC_* TZ
ClientAliveInterval 60
ClientAliveCountMax 3
MaxAuthTries 4
LoginGraceTime 45
EOF

chmod 0644 "${SSHD_DROPIN}"

# Validasi sintaks konfigurasi sshd sebelum dijalankan
if ! sshd -t; then
  echo "[ssh] ERROR: Validasi konfigurasi sshd gagal!"
  exit 1
fi

# Perbarui status.json
node -e '
const fs = require("fs");
const p = process.argv[1];
const configured = process.argv[2] === "true";
let data = {};
try { data = JSON.parse(fs.readFileSync(p, "utf8")); } catch (_) {}
data.ssh_configured = configured;
data.ssh_port = parseInt(process.argv[3], 10);
data.updated_at = new Date().toISOString();
fs.writeFileSync(p, JSON.stringify(data, null, 2), { mode: 0o600 });
' "${STATUS_FILE}" "${SSH_CONFIGURED}" "${SSH_PORT}"

log "OpenSSH Server dikonfigurasi pada port ${SSH_PORT} (PermitRootLogin=no, AllowUsers=${LOGIN_USERNAME}, PasswordAuth=${PASS_AUTH})."
