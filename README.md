# VORTEXA CLOUD VPS

Linux Cloud Server container berbasis **Ubuntu 24.04 LTS** yang dirancang khusus untuk **Railway** — menghadirkan pengalaman terminal SSH sungguhan melalui **Termius**, persistent storage dengan **Railway Volume**, process manager **Supervisor** (tanpa `systemd`), gateway `/health` hemat RAM, serta auto-installer idempotent untuk **F-IaNpanel**.

## Fitur Utama

- **Real Linux Container (Ubuntu 24.04 LTS)** dengan Bash, `apt`, `curl`, `wget`, `git`, `nano`, `vim`, `unzip`, `zip`, `tar`, `screen`, `tmux`, `Node.js 20 LTS`, `npm`, `PM2`, `Python 3`, `pip`, `venv`, dan `Nginx` (opsional, default nonaktif untuk menghemat RAM).
- **OpenSSH Aman**: user non-root `vortexa`, login root dinonaktifkan (`PermitRootLogin no`), password di-hash SHA-512 via `chpasswd` stdin, host key disimpan di persistent volume, tanpa password default maupun logging password.
- **Persistent Storage (`/data`)**: home directory `/home/vortexa` di-symlink ke `/data/home/vortexa`, konfigurasi & secret tersimpan di `/data/config/panel.env` (`chmod 600`), dan clone F-IaNpanel di `/data/fianpanel`.
- **Auto-Installer F-IaNpanel**: meng-clone `https://github.com/Lucav-star/F-IaNpanel.git`, memeriksa manifest resmi (`package.json`, `requirements.txt`, `install.sh`), mengelola secret kriptografis tanpa mengasumsikan panjang seragam, melewati instalasi ulang jika commit & dependency masih valid, serta melaporkan error secara jujur jika instalasi gagal.
- **Tanpa `systemd`**: seluruh service (`vortexa-gateway`, `sshd`, `fianpanel`, `nginx` opsional) dikelola oleh Supervisor dengan graceful shutdown (`SIGTERM`/`SIGINT`).
- **Gateway & Health Endpoint (`config.js`)**: Node.js zero-dependency pada `$PORT` dinamis Railway yang melayani `/health`, halaman status `/_vortexa`, serta reverse proxy HTTP + WebSocket ke F-IaNpanel.

## Struktur Project

```text
vortexa-cloud-vps/
├── Dockerfile
├── railway.json
├── startup.sh
├── config.js
├── .dockerignore
├── .env.example
├── scripts/
│   ├── setup-storage.sh
│   ├── setup-user.sh
│   ├── setup-ssh.sh
│   ├── install-panel.sh
│   ├── run-panel.sh
│   └── healthcheck.sh
├── supervisor/
│   └── services.conf
├── docs/
│   └── INSTALL.md
└── README.md
```

## Quick Start (Railway)

1. Push isi folder ini ke GitHub.
2. Buat project baru di Railway dari repository tersebut dan tambahkan **Volume** dengan mount path **`/data`**.
3. Set minimal Railway Variables berikut:
   - `LOGIN_USERNAME=vortexa`
   - `LOGIN_PASSWORD=<password-kuat-anda>`
   - `SSH_PORT=2222`
   - `TZ=Asia/Jakarta`
4. Di tab **Networking**:
   - Klik **Generate Domain** untuk Web Panel / `/health` (HTTPS otomatis).
   - Klik **Add TCP Proxy** ke port internal **`2222`** untuk SSH.
5. Hubungkan **Termius** ke host dan port publik dari TCP Proxy menggunakan username `vortexa`.

Panduan lengkap tersedia di [`docs/INSTALL.md`](docs/INSTALL.md).

## Keterbatasan Railway Free yang Perlu Diketahui

Project ini dioptimalkan agar hemat resource, namun **bukan** VM penuh dan tunduk pada batasan platform **Railway Free**:

- **Kuota & Sleep**: \$5 kredit pemakaian/bulan (tanpa kartu kredit); service akan **tidur setelah 5–10 menit idle** dan berhenti jika kredit habis hingga siklus berikutnya.
- **Batas Resource**: maksimal **1 vCPU / 0,5 GB RAM** per service, **1 GB** ephemeral disk, **0,5 GB** Volume storage, tanpa custom domain (hanya `*.up.railway.app`).
- **Bukan Full VM**: tidak ada akses kernel host, tidak ada virtualisasi KVM, tidak ada `systemd` asli, dan tidak ada Docker daemon di dalam container.
- **Instalasi `apt` oleh non-root**: karena container tidak menjalankan `sudo` untuk keamanan harian, instalasi paket tambahan melalui `apt` memerlukan akses root dari sisi build/container (`Dockerfile`), sementara aktivitas aplikasi harian berjalan sebagai `vortexa`.
- **Bandwidth & Uptime**: network egress dihitung per GB (\$0,05/GB) dari kredit bulanan, sehingga tidak ada bandwidth unlimited atau jaminan uptime 24/7 tanpa batas.
