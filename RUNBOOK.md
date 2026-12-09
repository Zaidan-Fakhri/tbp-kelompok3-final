# RUNBOOK Operasional & Finalisasi UK5 — Kelompok 3

## Bab 1: Arsitektur Sistem
- **Tier 1 (Gateway / Reverse Proxy)**: Nginx menerima trafik HTTP port 80 dan meneruskan ke `127.0.0.1:8000`.
- **Tier 2 (Backend Application)**: Service `webapp.service` berjalan sebagai user sistem `webapp` (`nologin`) dengan sandboxing systemd.
- **Tier 3 (Database)**: MariaDB berjalan lokal dengan `bind-address = 127.0.0.1` dan `skip-name-resolve = 1`, tidak terekspos ke IP publik.

## Bab 2 & Bab 4: Otomasi, Deployment, dan Backup Database
- Jalankan `sudo bash scripts/deploy_all.sh --env=production` (atau `sudo ./deploy.sh`).
- Jika `.env` belum ada, `scripts/02_install_deps.sh` membuatnya dari `env.example` dengan izin `0600` dan mengisi `DB_PASS` acak (`openssl rand -hex 16`), lalu membuat database dan user secara idempoten (`CREATE ... IF NOT EXISTS`).
- Backup terenkripsi AES-256 (`gpg`) dijalankan via `scripts/backup_db.sh` dan dijadwalkan harian lewat `/etc/cron.d/webapp-db-backup`.

## Bab 3: Clean VM Replication & Release
- Kembalikan VM AlmaLinux bersih ke snapshot `clean-base`, lalu jalankan:
  ```bash
  sudo bash scripts/deploy_all.sh --env=production
  sudo bash scripts/deploy_all.sh --env=production
  bash tests/verify_health.sh
  ```
- Kriteria lulus: nol prompt interaktif, exit code `0` pada run pertama dan kedua, durasi `< 5 menit` (`300s`), serta `verify_health.sh` exit `0`.
- Sebelum rilis tag `v1.0.0-final`, jalankan `bash scripts/check_secrets.sh` dan pastikan exit code `0`.

## Bab 5: Security, Resilience & Playbook Troubleshooting
- Jalankan `sudo bash tests/demo_chaos.sh` dan `bash tests/load_test.sh http://127.0.0.1/ 5000 100`.
- Jika terjadi gangguan saat demo:
  1. Cek `bash tests/verify_health.sh` dan `bash tests/health_check.sh`.
  2. Cek status layanan: `systemctl status nginx mariadb webapp --no-pager`.
  3. Cek log: `journalctl -xe -n 50 --no-pager` dan `journalctl -u webapp.service -n 50 --no-pager`.
  4. Cek port/socket: `ss -tulpn`.

## Bab 6: Lampiran Audit Trail
- **CIS / Hardening**: isolasi loopback MariaDB, firewalld/ufw, sandboxing `webapp.service`, pembatasan izin file sensitif, dan `scripts/check_secrets.sh`.
- **Nmap**: verifikasi port `3306` dan `8000` tidak terbuka ke luar (`closed`/`filtered`).
- **ApacheBench (`ab -n 5000 -c 100`)**: catat `Requests per second`, `Time per request`, dan `Failed requests = 0`.
- **Riwayat Revisi**: catat commit/PR dan hasil verifikasi final sebelum rilis tag `v1.0.0-final`.
