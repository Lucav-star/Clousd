'use strict';

/**
 * VORTEXA CLOUD VPS - Runtime Gateway, Secret Manager & Health Server
 * Zero external dependencies (pure Node.js built-in modules) for low RAM footprint on Railway Free.
 *
 * Modes:
 *   node config.js --init-secrets   Validate/generate & persist panel secrets securely (never logs values)
 *   node config.js --check-env      Validate Railway environment variables (never logs values)
 *   node config.js --serve          Run HTTP server on $PORT with /health endpoint & reverse proxy to F-IaNpanel
 */

const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');

const DATA_DIR = process.env.DATA_DIR || '/data';
const CONFIG_DIR = path.join(DATA_DIR, 'config');
const PANEL_DIR = path.join(DATA_DIR, 'fianpanel');
const PANEL_ENV_FILE = path.join(CONFIG_DIR, 'panel.env');
const STATUS_FILE = path.join(CONFIG_DIR, 'status.json');

const PUBLIC_PORT = parseInt(process.env.PORT || '8080', 10);
const PANEL_INTERNAL_PORT = parseInt(process.env.PANEL_INTERNAL_PORT || '3000', 10);
const SSH_PORT = parseInt(process.env.SSH_PORT || '2222', 10);
const LOGIN_USERNAME = (process.env.LOGIN_USERNAME || 'vortexa').trim();

/**
 * Safe username validation (POSIX portable username).
 */
function isValidUsername(name) {
  return /^[a-z_][a-z0-9_-]{0,31}$/.test(name);
}

/**
 * Parse a simple KEY=VALUE env file without printing secret values.
 */
function parseEnvFile(filePath) {
  const result = {};
  if (!fs.existsSync(filePath)) return result;
  const raw = fs.readFileSync(filePath, 'utf8');
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const eqIdx = trimmed.indexOf('=');
    if (eqIdx === -1) continue;
    const key = trimmed.slice(0, eqIdx).trim();
    let val = trimmed.slice(eqIdx + 1).trim();
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1);
    }
    if (key) result[key] = val;
  }
  return result;
}

/**
 * Inspect F-IaNpanel .env.example (if cloned) to detect documented secret keys/hints.
 * Never assumes every secret must share the exact same length or encoding.
 */
function detectPanelEnvHints() {
  const hints = {};
  const candidates = ['.env.example', '.env.sample', '.env.template', 'config/.env.example'];
  for (const rel of candidates) {
    const full = path.join(PANEL_DIR, rel);
    if (fs.existsSync(full)) {
      const parsed = parseEnvFile(full);
      Object.assign(hints, parsed);
    }
  }
  return hints;
}

/**
 * Infer conservative secure secret length/format based on key name and .env.example hint.
 */
function generateSecretForKey(key, exampleVal) {
  const ex = (exampleVal || '').trim();

  // If example looks like a 64-char hex (AES-256 32-byte key)
  if (/^[0-9a-fA-F]{64}$/.test(ex)) {
    return crypto.randomBytes(32).toString('hex');
  }
  // If example looks like a 32-char hex (16-byte key)
  if (/^[0-9a-fA-F]{32}$/.test(ex)) {
    return crypto.randomBytes(16).toString('hex');
  }
  // ENCRYPTION_KEY: default to 32 bytes hex (64 chars) compatible with AES-256-GCM/CBC
  if (key === 'ENCRYPTION_KEY') {
    return crypto.randomBytes(32).toString('hex');
  }
  // JWT_SECRET: 64 bytes base64url (high entropy, URL-safe, no trailing padding issues)
  if (key === 'JWT_SECRET') {
    return crypto.randomBytes(48).toString('base64url');
  }
  // SESSION_SECRET: 32 bytes base64url
  if (key === 'SESSION_SECRET') {
    return crypto.randomBytes(32).toString('base64url');
  }
  return crypto.randomBytes(32).toString('hex');
}

/**
 * Validate secret presence and minimal sanity length without assuming uniform length.
 */
function validateSecret(key, value) {
  if (!value || typeof value !== 'string') {
    return { valid: false, reason: 'kosong' };
  }
  if (key === 'ENCRYPTION_KEY' && value.length < 16) {
    return { valid: false, reason: 'terlalu pendek (minimal 16 karakter; disarankan 32-byte hex / 64 karakter untuk AES-256)' };
  }
  if (key === 'JWT_SECRET' && value.length < 24) {
    return { valid: false, reason: 'terlalu pendek (minimal 24 karakter)' };
  }
  if (key === 'SESSION_SECRET' && value.length < 24) {
    return { valid: false, reason: 'terlalu pendek (minimal 24 karakter)' };
  }
  return { valid: true, reason: 'ok' };
}

/**
 * Initialize or validate persisted panel secrets in /data/config/panel.env (chmod 0600).
 * Never prints secret values to stdout/stderr.
 */
function initSecrets() {
  fs.mkdirSync(CONFIG_DIR, { recursive: true, mode: 0o700 });
  const existing = parseEnvFile(PANEL_ENV_FILE);
  const hints = detectPanelEnvHints();

  const output = { ...existing };
  const secretKeys = ['SESSION_SECRET', 'ENCRYPTION_KEY', 'JWT_SECRET'];

  // Panel username (defaults to LOGIN_USERNAME if not provided)
  output.PANEL_USERNAME = (process.env.PANEL_USERNAME || existing.PANEL_USERNAME || LOGIN_USERNAME).trim();

  // Panel password: prefer env var, then existing persisted value.
  // Never use a weak hardcoded password. If missing, generate a strong random one in panel.env (never logged).
  if (process.env.PANEL_PASSWORD && process.env.PANEL_PASSWORD.length > 0) {
    output.PANEL_PASSWORD = process.env.PANEL_PASSWORD;
    console.log('[config] PANEL_PASSWORD: menggunakan nilai dari Railway Variables.');
  } else if (existing.PANEL_PASSWORD && existing.PANEL_PASSWORD.length > 0) {
    console.log('[config] PANEL_PASSWORD: menggunakan nilai tersimpan di persistent volume.');
  } else {
    output.PANEL_PASSWORD = crypto.randomBytes(18).toString('base64url');
    console.log('[config] PERINGATAN: PANEL_PASSWORD belum diset di Railway Variables. Password acak kriptografis telah disimpan ke /data/config/panel.env (tidak dicetak ke log). Disarankan menyetel PANEL_PASSWORD melalui Railway Variables.');
  }

  for (const key of secretKeys) {
    const envVal = process.env[key];
    const currentVal = envVal && envVal.length > 0 ? envVal : existing[key];
    const check = validateSecret(key, currentVal);

    if (check.valid) {
      output[key] = currentVal;
      const src = envVal && envVal.length > 0 ? 'Railway Variables' : 'persistent volume';
      console.log(`[config] ${key}: valid (sumber: ${src}, panjang: ${currentVal.length} karakter).`);
    } else if (envVal && envVal.length > 0) {
      // User explicitly supplied a secret that failed validation — warn clearly without exposing value
      console.error(`[config] ERROR: ${key} dari Railway Variables tidak memenuhi standar keamanan: ${check.reason}`);
      process.exit(1);
    } else {
      output[key] = generateSecretForKey(key, hints[key]);
      console.log(`[config] ${key}: dibuat secara kriptografis dan disimpan ke persistent volume (panjang: ${output[key].length} karakter).`);
    }
  }

  output.PORT = String(PANEL_INTERNAL_PORT);
  output.PANEL_PORT = String(PANEL_INTERNAL_PORT);

  const lines = [
    '# Auto-generated by VORTEXA CLOUD VPS (DO NOT COMMIT OR SHARE)',
    `# Updated: ${new Date().toISOString()}`,
    ...Object.entries(output).map(([k, v]) => `${k}="${String(v).replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`),
    ''
  ];

  fs.writeFileSync(PANEL_ENV_FILE, lines.join('\n'), { mode: 0o600 });
  fs.chmodSync(PANEL_ENV_FILE, 0o600);
  console.log('[config] File konfigurasi panel aman tersimpan di /data/config/panel.env (mode 0600).');
}

/**
 * Validate core environment inputs (no secrets printed).
 */
function checkEnv() {
  let ok = true;
  if (!isValidUsername(LOGIN_USERNAME)) {
    console.error(`[config] ERROR: LOGIN_USERNAME tidak valid ("${LOGIN_USERNAME}"). Gunakan huruf kecil, angka, "_" atau "-".`);
    ok = false;
  }
  if (LOGIN_USERNAME === 'root') {
    console.error('[config] ERROR: LOGIN_USERNAME tidak boleh "root" demi keamanan.');
    ok = false;
  }
  if (!Number.isInteger(SSH_PORT) || SSH_PORT < 1 || SSH_PORT > 65535) {
    console.error(`[config] ERROR: SSH_PORT tidak valid (${process.env.SSH_PORT}).`);
    ok = false;
  }
  if (!Number.isInteger(PUBLIC_PORT) || PUBLIC_PORT < 1 || PUBLIC_PORT > 65535) {
    console.error(`[config] ERROR: PORT tidak valid (${process.env.PORT}).`);
    ok = false;
  }
  if (!process.env.LOGIN_PASSWORD || process.env.LOGIN_PASSWORD.length === 0) {
    console.warn('[config] PERINGATAN: LOGIN_PASSWORD belum diset di Railway Variables. Login SSH akan dinonaktifkan hingga LOGIN_PASSWORD dikonfigurasi.');
  } else if (process.env.LOGIN_PASSWORD.length < 8) {
    console.warn('[config] PERINGATAN: LOGIN_PASSWORD kurang dari 8 karakter. Disarankan minimal 12 karakter.');
  }
  if (!ok) process.exit(1);
  console.log(`[config] Validasi environment dasar selesai (user=${LOGIN_USERNAME}, ssh_port=${SSH_PORT}, web_port=${PUBLIC_PORT}).`);
}

function readStatus() {
  try {
    if (fs.existsSync(STATUS_FILE)) {
      return JSON.parse(fs.readFileSync(STATUS_FILE, 'utf8'));
    }
  } catch (_) {}
  return {
    panel_installed: false,
    panel_status: 'initializing',
    panel_message: 'Panel status file belum tersedia.',
    ssh_configured: false
  };
}

function checkTcpPort(port, timeoutMs = 600) {
  const net = require('net');
  return new Promise((resolve) => {
    const socket = new net.Socket();
    let settled = false;
    const done = (val) => {
      if (settled) return;
      settled = true;
      socket.destroy();
      resolve(val);
    };
    socket.setTimeout(timeoutMs);
    socket.once('connect', () => done(true));
    socket.once('timeout', () => done(false));
    socket.once('error', () => done(false));
    socket.connect(port, '127.0.0.1');
  });
}

function renderStatusHtml(status, sshUp, panelUp) {
  const badge = (ok, labelOk, labelFail) =>
    `<span style="display:inline-block;padding:3px 10px;border-radius:999px;font-size:12px;font-weight:600;background:${ok ? '#064e3b' : '#7f1d1d'};color:${ok ? '#6ee7b7' : '#fecaca'}">${ok ? labelOk : labelFail}</span>`;

  return `<!doctype html>
<html lang="id">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>VORTEXA CLOUD VPS</title>
  <style>
    body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#0b1120;color:#e2e8f0;padding:32px 20px}
    .card{max-width:680px;margin:0 auto;background:#111827;border:1px solid #1f2937;border-radius:14px;padding:24px}
    h1{margin:0 0 6px;font-size:22px;letter-spacing:.3px}
    p.sub{margin:0 0 20px;color:#94a3b8;font-size:14px}
    .row{display:flex;justify-content:space-between;align-items:center;padding:12px 0;border-top:1px solid #1f2937;gap:12px}
    code{background:#1e293b;padding:2px 6px;border-radius:6px;font-size:13px;color:#93c5fd}
    .note{margin-top:20px;padding:12px 14px;border-radius:10px;background:#0f172a;border:1px solid #1e293b;color:#cbd5e1;font-size:13px;line-height:1.5}
  </style>
</head>
<body>
  <div class="card">
    <h1>VORTEXA CLOUD VPS</h1>
    <p class="sub">Ubuntu 24.04 LTS Container &middot; Railway Cloud Runtime</p>
    <div class="row"><span>OpenSSH Server (port <code>${SSH_PORT}</code>)</span>${badge(sshUp, 'AKTIF', 'BELUM AKTIF')}</div>
    <div class="row"><span>F-IaNpanel Web Service (internal <code>${PANEL_INTERNAL_PORT}</code>)</span>${badge(panelUp, 'AKTIF', (status.panel_status || 'OFFLINE').toUpperCase())}</div>
    <div class="row"><span>Persistent Volume (<code>${DATA_DIR}</code>)</span>${badge(fs.existsSync(DATA_DIR), 'TERSEDIA', 'TIDAK ADA')}</div>
    <div class="row"><span>Default User</span><code>${LOGIN_USERNAME}</code></div>
    <div class="note">
      <strong>Status Panel:</strong> ${String(status.panel_message || 'Menunggu instalasi atau startup F-IaNpanel.')}<br>
      Endpoint healthcheck: <code>/health</code>
    </div>
  </div>
</body>
</html>`;
}

/**
 * Lightweight HTTP Gateway on Railway's dynamic $PORT:
 * - GET /health       -> Always responds with JSON health status (200 while gateway is healthy)
 * - GET /_vortexa     -> Diagnostic status page
 * - All other routes  -> Reverse proxy to F-IaNpanel on 127.0.0.1:$PANEL_INTERNAL_PORT, or status page if offline
 */
function serveGateway() {
  const server = http.createServer(async (req, res) => {
    const reqUrl = (req.url || '/').split('?')[0];

    if (reqUrl === '/health' || reqUrl === '/healthz') {
      const status = readStatus();
      const [sshUp, panelUp] = await Promise.all([
        checkTcpPort(SSH_PORT),
        checkTcpPort(PANEL_INTERNAL_PORT)
      ]);
      const payload = {
        service: 'vortexa-cloud-vps',
        status: 'ok',
        uptime_seconds: Math.floor(process.uptime()),
        timezone: process.env.TZ || 'Asia/Jakarta',
        storage_mounted: Boolean(status.volume_mounted),
        ssh: {
          port: SSH_PORT,
          listening: sshUp,
          configured: Boolean(status.ssh_configured)
        },
        panel: {
          internal_port: PANEL_INTERNAL_PORT,
          listening: panelUp,
          installed: Boolean(status.panel_installed),
          state: status.panel_status || 'unknown',
          message: status.panel_message || ''
        }
      };
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(JSON.stringify(payload, null, 2));
      return;
    }

    if (reqUrl === '/_vortexa') {
      const status = readStatus();
      const [sshUp, panelUp] = await Promise.all([
        checkTcpPort(SSH_PORT),
        checkTcpPort(PANEL_INTERNAL_PORT)
      ]);
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(renderStatusHtml(status, sshUp, panelUp));
      return;
    }

    // Reverse proxy to F-IaNpanel internal port
    const proxyReq = http.request(
      {
        hostname: '127.0.0.1',
        port: PANEL_INTERNAL_PORT,
        path: req.url,
        method: req.method,
        headers: {
          ...req.headers,
          host: req.headers.host || `127.0.0.1:${PUBLIC_PORT}`,
          'x-forwarded-for': req.headers['x-forwarded-for'] || req.socket.remoteAddress || '',
          'x-forwarded-proto': req.headers['x-forwarded-proto'] || 'https'
        },
        timeout: 30000
      },
      (proxyRes) => {
        res.writeHead(proxyRes.statusCode || 502, proxyRes.headers);
        proxyRes.pipe(res, { end: true });
      }
    );

    proxyReq.on('error', async () => {
      if (res.headersSent) return;
      const status = readStatus();
      const sshUp = await checkTcpPort(SSH_PORT);
      res.writeHead(503, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(renderStatusHtml(status, sshUp, false));
    });

    req.pipe(proxyReq, { end: true });
  });

  // WebSocket upgrade passthrough for F-IaNpanel terminal/realtime features
  server.on('upgrade', (req, clientSocket, head) => {
    const net = require('net');
    const upstream = net.connect(PANEL_INTERNAL_PORT, '127.0.0.1', () => {
      const headerLines = [`${req.method} ${req.url} HTTP/${req.httpVersion}`];
      for (const [k, v] of Object.entries(req.headers)) {
        if (v !== undefined) headerLines.push(`${k}: ${v}`);
      }
      upstream.write(headerLines.join('\r\n') + '\r\n\r\n');
      if (head && head.length) upstream.write(head);
      upstream.pipe(clientSocket);
      clientSocket.pipe(upstream);
    });
    upstream.on('error', () => clientSocket.destroy());
    clientSocket.on('error', () => upstream.destroy());
  });

  server.listen(PUBLIC_PORT, '0.0.0.0', () => {
    console.log(`[gateway] HTTP gateway & /health aktif di 0.0.0.0:${PUBLIC_PORT} -> proxy panel 127.0.0.1:${PANEL_INTERNAL_PORT}`);
  });

  const shutdown = (signal) => {
    console.log(`[gateway] Menerima ${signal}, menutup HTTP server secara graceful...`);
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 5000).unref();
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

const arg = process.argv[2] || '--serve';
if (arg === '--init-secrets') {
  initSecrets();
} else if (arg === '--check-env') {
  checkEnv();
} else if (arg === '--serve') {
  serveGateway();
} else {
  console.error(`Argumen tidak dikenal: ${arg}`);
  process.exit(1);
}
