# Panduan Instalasi & Deployment VORTEXA CLOUD VPS (Railway)

Dokumen ini menjelaskan langkah lengkap men-deploy **VORTEXA CLOUD VPS** (container Ubuntu 24.04 LTS dengan OpenSSH Server, Railway Volume persistent storage, Supervisor, dan auto-installer F-IaNpanel) ke **Railway**, menghubungkan domain publik, serta mengakses server melalui **Termius**.

## 1. Persiapan Repository

1. Ekstrak arsip `vortexa-cloud-vps.zip`.
2. Push isi folder `vortexa-cloud-vps/` ke repository GitHub Anda (pastikan `.env` tidak ikut ter-commit).

## 2. Buat Project & Volume di Railway

1. Buka dashboard [Railway](https://railway.com) → **New Project** → **Deploy from GitHub repo** dan pilih repository `vortexa-cloud-vps`.
2. Tambahkan **Volume** pada service tersebut:
   - Buka tab **Settings / Volumes** → **Add Volume**.
   - Set **Mount Path** ke: `/data`
   - Seluruh home directory user (`vortexa`), SSH host keys, data aplikasi, file konfigurasi panel (`/data/config/panel.env`), dan clone F-IaNpanel (`/data/fianpanel`) disimpan di `/data`.

## 3. Atur Railway Variables

Masuk ke tab **Variables** pada service Anda dan tambahkan variabel berikut:

| Variabel | Wajib | Nilai / Keterangan |
| :--- | :---: | :--- |
| `LOGIN_USERNAME` | Ya | `vortexa` (non-root; `root` ditolak otomatis) |
| `LOGIN_PASSWORD` | Ya | Password SSH kuat (minimal 12 karakter). Tidak ada password default; jika dikosongkan, login SSH dikunci |
| `SSH_PORT` | Ya | `2222` |
| `TZ` | Ya | `Asia/Jakarta` |
| `PANEL_INTERNAL_PORT` | Opsional | `3000` (port internal F-IaNpanel) |
| `PANEL_USERNAME` | Opsional | Default mengikuti `LOGIN_USERNAME` (`vortexa`) |
| `PANEL_PASSWORD` | Disarankan | Jika kosong, dibuat acak secara kriptografis di `/data/config/panel.env` (tidak dicetak ke log) |
| `SESSION_SECRET` | Opsional | Dibuat otomatis jika kosong (min. 24 karakter) |
| `ENCRYPTION_KEY` | Opsional | Dibuat otomatis jika kosong (default 32-byte hex / 64 karakter) |
| `JWT_SECRET` | Opsional | Dibuat otomatis jika kosong (min. 24 karakter) |
| `PANEL_REPO_URL` | Opsional | Default: `https://github.com/Lucav-star/F-IaNpanel.git` |
| `PANEL_BRANCH` | Opsional | Default: `main` |
| `GITHUB_TOKEN` | Opsional | Hanya diperlukan jika repository F-IaNpanel bersifat **private** |
| `PANEL_START_CMD` | Opsional | Override perintah start panel jika deteksi otomatis tidak menemukan entrypoint |
| `ENABLE_NGINX` | Opsional | Default `false` (hemat RAM di Railway Free); ubah ke `true` jika memerlukan Nginx |

> **Penting:** Railway secara otomatis menyuntikkan variabel `PORT` untuk layanan web publik. Gateway Node.js di `config.js` akan otomatis mendengarkan pada `$PORT`, menyediakan endpoint `/health`, dan meneruskan request HTTP + WebSocket ke F-IaNpanel pada `127.0.0.1:$PANEL_INTERNAL_PORT`.

## 4. Aktifkan Public Domain & TCP Proxy

### A. HTTP Web Panel (HTTPS otomatis via Railway)
1. Buka tab **Settings** → **Networking** → **Public Networking**.
2. Klik **Generate Domain** untuk mendapatkan domain `*.up.railway.app` dengan HTTPS (TLS 1.2/1.3).
3. Verifikasi health endpoint: buka `https://<domain-anda>.up.railway.app/health`.
4. Halaman diagnostik ringan tersedia di `https://<domain-anda>.up.railway.app/_vortexa`.
5. Saat F-IaNpanel aktif di port internal `3000`, seluruh route selain `/health` dan `/_vortexa` otomatis diteruskan ke F-IaNpanel.

> Catatan: Pada paket **Railway Free**, custom domain tidak tersedia (hanya domain `*.up.railway.app`). Custom domain tersedia mulai paket Hobby.

### B. SSH via Railway TCP Proxy
1. Di tab **Settings** → **Networking** → **TCP Proxy**, klik **Add TCP Proxy**.
2. Masukkan port internal container: **`2222`** (harus sama dengan `SSH_PORT`).
3. Railway akan menampilkan alamat proxy publik, misalnya:
   `monorail.proxy.rlwy.net:12345`

## 5. Koneksi Menggunakan Termius

1. Buka aplikasi **Termius** (Desktop / Mobile).
2. Klik **New Host**.
3. Isi detail koneksi:
   - **Alias**: `VORTEXA CLOUD VPS`
   - **Hostname**: host dari TCP Proxy Railway (contoh: `monorail.proxy.rlwy.net`)
   - **Port**: port publik dari TCP Proxy Railway (contoh: `12345`, **bukan** `2222`)
   - **Username**: `vortexa`
   - **Password**: nilai `LOGIN_PASSWORD` di Railway Variables
4. Simpan dan hubungkan. Karena SSH host key disimpan di `/data/ssh/host_keys`, Anda tidak akan mendapat peringatan perubahan host key setelah restart.

Atau via terminal biasa:
```bash
ssh -p <PORT_TCP_PROXY> vortexa@<HOST_TCP_PROXY>
```

## 6. Menjalankan Aplikasi Node.js, Python & Process Manager

Di dalam sesi SSH `vortexa`:
- Simpan proyek di `/data/apps/` (atau `$HOME`, yang otomatis terhubung ke `/data/home/vortexa`).
- Cek software:
  ```bash
  node -v && npm -v && pm2 -v && python3 --version && pip3 --version
  ```
- Jalankan proses background selama container aktif:
  ```bash
  pm2 start app.js --name my-app
  # atau dengan screen / tmux
  tmux new -s sesi-kerja
  ```

## 7. Pemeriksaan Pasca-Deployment (Checklist)

1. Build Docker selesai tanpa error.
2. Log menampilkan `[storage] Railway Volume terdeteksi ter-mount di /data.`
3. Log menampilkan `[ssh] OpenSSH Server dikonfigurasi pada port 2222 (PermitRootLogin=no, AllowUsers=vortexa, PasswordAuth=yes).`
4. Tidak ada password, `JWT_SECRET`, `SESSION_SECRET`, atau `ENCRYPTION_KEY` yang tercetak di log.
5. Endpoint `/health` mengembalikan JSON dengan `"status": "ok"` dan `"ssh.listening": true`.
6. Login Termius sebagai `vortexa` berhasil dan perintah dasar (`ls`, `curl`, `git`, `node`, `python3`) berjalan normal.
7. File di `~` tetap ada setelah container restart.

## 8. Troubleshooting F-IaNpanel

- Jika log menampilkan `Gagal meng-clone https://github.com/Lucav-star/F-IaNpanel.git`, pastikan repository bersifat publik atau tambahkan `GITHUB_TOKEN` di Railway Variables.
- Jika repository menggunakan `install.sh` yang bergantung pada `systemd`, script installer akan berhenti dengan pesan error jelas (tanpa mengklaim instalasi berhasil) dan tidak membuat container crash-loop. Sesuaikan `PANEL_START_CMD` atau jalankan service kompatibel container.
- Untuk melihat seluruh log startup, cek tab **Deployments** → **View Logs** di Railway.
