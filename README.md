# Arsitektur Multi-Tier & Otomasi Bash

Proyek Team-Based UK5 (Milestone 2 dan Milestone 3) mata kuliah Praktikum Sistem Operasi, Sekolah Vokasi UNS.
Satu perintah, `./deploy.sh`, menyiapkan seluruh server web (gateway Nginx, aplikasi backend
sebagai service systemd, dan database MariaDB) secara otomatis dan **idempoten**: dijalankan
sekali atau berkali-kali, keadaan akhir sistem tetap sama dan tidak error.

## Arsitektur

```text
 [ Internet / Public Client ]
            |  Port 80/443 (TCP)
            v
 [ Tier 1: Nginx Gateway / Reverse Proxy ]
            |  HTTP ke 127.0.0.1:8000 (loopback)
            v
 [ Tier 2: Backend App (systemd service: webapp) ]
            |  TCP 3306 (loopback saja)
            v
 [ Tier 3: Database MariaDB (terisolasi, bind 127.0.0.1) ]
```

Prinsip desain:

- **Isolasi layanan**: database hanya listen di `127.0.0.1`, tidak terekspos ke IP publik.
- **Least privilege**: aplikasi berjalan sebagai user sistem `webapp` tanpa shell (`/sbin/nologin`).
- **Idempotensi**: setiap skrip mengecek kondisi sebelum mengubah sistem.
- **Zero hardcoded credentials**: password dan secret hanya dari file `.env` berizin `0600`.

## Prasyarat

- Salah satu OS: **AlmaLinux**, **Rocky Linux**, atau **Ubuntu** (juga Debian/RHEL/Fedora).
- Akses `sudo` (atau login sebagai root).
- Koneksi internet untuk mengunduh paket.

## Quick Start

Satu perintah, tanpa input apa pun (zero-touch):

```bash
git clone https://github.com/Zaidan-Fakhri/tbp-kelompok3-final.git
cd tbp-kelompok3-final
chmod +x deploy.sh
sudo ./deploy.sh
```

Pada deployment pertama, jika file `.env` belum ada, `scripts/02_install_deps.sh` membuatnya
otomatis dari `env.example` dan mengisi `DB_PASS` dengan password acak (izin file `0600`).
Database dan user aplikasi juga dibuat otomatis dari nilai di `.env`. Untuk memakai nilai
sendiri, salin `env.example` menjadi `.env` dan isi sebelum menjalankan `deploy.sh`.

Setelah selesai, jalankan pengujian otomatis:

```bash
bash tests/health_check.sh
```

## Struktur Direktori

```text
project-root/
├── README.md                    # Arsitektur & Quick Start
├── deploy.sh                    # Master Idempotent Installer
├── env.example                  # Template environment variable
├── app/
│   └── app.py                   # Backend sederhana (127.0.0.1:8000)
├── systemd/
│   └── webapp.service           # Custom systemd unit (sandboxed)
├── configs/
│   └── nginx.conf.template      # Template Nginx reverse proxy (envsubst)
├── scripts/
│   ├── 01_setup_users.sh        # Provisioning user, group, direktori
│   ├── 02_install_deps.sh       # Instalasi paket (RHEL & Debian/Ubuntu)
│   ├── 03_configure_sec.sh      # Firewall, SELinux, bind-address database
│   ├── 04_deploy_services.sh    # Pasang app.py, unit systemd, konfigurasi Nginx
│   ├── 05_network_isolation.sh  # (Milestone 3) Isolasi jaringan dan database
│   └── 06_fim_logrotate.sh      # (Milestone 3) File integrity monitoring & logrotate
└── tests/
    ├── health_check.sh          # Smoke test & load test ringan
    └── replication_audit.sh     # (Milestone 3) Audit replikasi untuk tim lain
```

## Menguji Idempotensi

Jalankan installer **dua kali berturut-turut** pada VM yang bersih. Keduanya harus selesai
tanpa error (exit code 0) dan run kedua tidak boleh menduplikasi konfigurasi apa pun.

```bash
sudo ./deploy.sh; echo "Run 1 exit code: $?"
sudo ./deploy.sh; echo "Run 2 exit code: $?"
bash tests/health_check.sh
```

Pada run kedua, `.env` tidak dibuat ulang (password tetap sama), database tetap siap, dan skrip keamanan hanya mencetak pesan `[INFO] ... sudah ...` dan tidak
mengubah firewall, SELinux, maupun konfigurasi database.

## Keamanan yang Diterapkan (`scripts/03_configure_sec.sh`)

| Komponen | RHEL family (AlmaLinux/Rocky) | Debian family (Ubuntu) |
|---|---|---|
| Firewall | `firewalld` aktif, layanan `http` dibuka | `ufw`: SSH diizinkan dulu, lalu `Nginx HTTP`, lalu aktif |
| SELinux | Boolean `httpd_can_network_connect=on` | tidak berlaku |
| Database | `bind-address = 127.0.0.1` di konfigurasi MariaDB | sama |

## Milestone 3: Network Isolation & Peer Testing

Milestone 3 menambah isolasi jaringan, hardening otomatis, file integrity monitoring (FIM),
dan pengujian silang antar-tim. `deploy.sh` menjalankan modul 01 sampai 04 sebagai modul wajib.
Modul 05 dan 06 bersifat opsional: jika filenya belum ada, `deploy.sh` mencetak `[WARN]`
lalu melanjutkan, dan otomatis menjalankannya begitu file tersebut tersedia. Modul 06 selalu
dijalankan paling akhir agar baseline FIM dibuat setelah semua konfigurasi selesai.

| Komponen | Fungsi | Status |
|---|---|---|
| `scripts/05_network_isolation.sh` | `bind-address` 127.0.0.1, zona firewalld, SSH key-only (kondisional) | Dalam pengerjaan |
| `scripts/06_fim_logrotate.sh` | Baseline SHA-256, pengecekan berkala via cron, logrotate 30 hari | Dalam pengerjaan |
| `tests/chaos_test.sh` | Injeksi kegagalan (kill proses, database, file sementara) | Dalam pengerjaan |
| `tests/replication_audit.sh` | Menjalankan `deploy.sh` tim lain dua kali, mencatat durasi dan exit code | Selesai |

Menjalankan audit replikasi pada repositori tim lain (gunakan VM bersih):

```bash
sudo bash tests/replication_audit.sh ~/repo-tim-lain deploy.sh
```

## Pemeriksaan Kualitas

```bash
# Linting seluruh skrip (harus bersih tanpa peringatan)
shellcheck deploy.sh scripts/*.sh tests/*.sh

# Smoke test: service aktif, Nginx merespons, port 3306 tidak terekspos, load test 20 request
bash tests/health_check.sh
```

## Tim

Kelompok 3, Program Studi Sarjana Terapan Teknologi Informasi dan Kecerdasan Artifisial, Sekolah Vokasi UNS.

| No | Anggota | Peran Milestone 2 | Peran Milestone 3 |
|---|---|---|---|
| 1 | Muhammad Zaidan Fakhri | Integrator & Master Installer | Integrator & Koordinator Audit |
| 2 | Muhammad Fatih | Provisioning & Dependensi | Network & Database Isolation |
| 3 | Nauval Fadil Barata | Systemd & Gateway Nginx | Resilience & Chaos Testing |
| 4 | Octa Fitria Aziza | Keamanan, Dokumentasi & QA | Hardening, FIM & QA |
