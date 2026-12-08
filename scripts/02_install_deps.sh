#!/usr/bin/env bash
# scripts/02_install_deps.sh
# Siapkan .env (otomatis jika belum ada), pasang paket, aktifkan service,
# lalu buat database dan user aplikasi secara idempoten.
# Membutuhkan variabel dari deploy.sh: OS_ID dan DEPLOY_ROOT.
set -euo pipefail
set -o errtrace

# Handler kegagalan: tampilkan perintah dan baris yang gagal.
on_error() {
    local line_no="$1"
    local last_cmd="$2"
    echo "[CRITICAL ERROR] Perintah '${last_cmd}' gagal di baris ${line_no}!" >&2
    exit 1
}
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR
trap 'echo "[INFO] Skrip dibatalkan oleh pengguna." >&2; exit 130' INT TERM

: "${OS_ID:?Variabel OS_ID harus di-export oleh deploy.sh}"
: "${DEPLOY_ROOT:?Variabel DEPLOY_ROOT harus di-export oleh deploy.sh}"

ENV_FILE="${DEPLOY_ROOT}/.env"
ENV_EXAMPLE="${DEPLOY_ROOT}/env.example"

run_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    else
        sudo "$@"
    fi
}

# Password acak 32 karakter heksadesimal (aman untuk sed dan SQL).
generate_secret() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 16
    else
        head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n'
    fi
}

# 1. Siapkan .env: dibuat otomatis dari env.example jika belum ada (zero-touch)
if [ ! -f "$ENV_FILE" ]; then
    if [ ! -f "$ENV_EXAMPLE" ]; then
        echo "[ERROR] File .env dan env.example sama-sama tidak ada di ${DEPLOY_ROOT}." >&2
        exit 1
    fi
    cp "$ENV_EXAMPLE" "$ENV_FILE"
    echo "[INFO] File .env dibuat otomatis dari env.example."
fi

# File berisi secret: batasi aksesnya hanya untuk pemilik
chmod 0600 "$ENV_FILE"
# Jika dijalankan dengan sudo, kembalikan kepemilikan ke user pemanggil
if [ -n "${SUDO_USER:-}" ] && [ "$(id -u)" -eq 0 ]; then
    chown "${SUDO_USER}:" "$ENV_FILE"
fi

# 2. Muat variabel dari .env
set -a
# shellcheck source=/dev/null
source "$ENV_FILE"
set +a

# 3. Isi DB_PASS dengan password acak jika masih kosong
if [ -z "${DB_PASS:-}" ]; then
    DB_PASS="$(generate_secret)"
    if grep -q '^DB_PASS=' "$ENV_FILE"; then
        sed -i "s|^DB_PASS=.*|DB_PASS=${DB_PASS}|" "$ENV_FILE"
    else
        printf 'DB_PASS=%s\n' "$DB_PASS" >> "$ENV_FILE"
    fi
    echo "[INFO] DB_PASS kosong: password acak dibuat dan disimpan di .env (izin 0600)."
fi

# 4. Validasi variabel wajib dan format nilainya
: "${DB_NAME:?Variabel DB_NAME wajib didefinisikan!}"
: "${DB_USER:?Variabel DB_USER wajib didefinisikan!}"
: "${DB_PASS:?Variabel DB_PASS wajib didefinisikan!}"

if [[ ! "$DB_NAME" =~ ^[A-Za-z0-9_]+$ ]] || [[ ! "$DB_USER" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "[ERROR] DB_NAME dan DB_USER hanya boleh berisi huruf, angka, dan underscore." >&2
    exit 1
fi
if [[ "$DB_PASS" == *"'"* ]] || [[ "$DB_PASS" == *"\\"* ]]; then
    echo "[ERROR] DB_PASS tidak boleh mengandung tanda kutip tunggal atau backslash." >&2
    exit 1
fi
echo "[INFO] File .env valid: DB_NAME, DB_USER, dan DB_PASS terisi."

# 5. Pasang paket sesuai keluarga distro
case "$OS_ID" in
    rhel|rocky|almalinux|centos|fedora)
        echo "[INFO] Memasang paket pada keluarga RHEL..."
        run_root dnf install -y nginx mariadb-server python3-pip
        ;;
    ubuntu|debian)
        echo "[INFO] Memasang paket pada keluarga Debian/Ubuntu..."
        run_root env DEBIAN_FRONTEND=noninteractive apt-get update -y
        run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y \
            nginx mariadb-server python3-pip
        ;;
    *)
        echo "[ERROR] Distro ${OS_ID} belum didukung!" >&2
        exit 1
        ;;
esac

# 6. Aktifkan dan jalankan service
run_root systemctl enable --now mariadb
run_root systemctl enable --now nginx
echo "[SUCCESS] Paket terpasang dan service mariadb serta nginx sudah aktif."

# 7. Buat database dan user aplikasi (idempoten)
if command -v mariadb >/dev/null 2>&1; then
    DB_CLI="mariadb"
else
    DB_CLI="mysql"
fi

echo "[INFO] Menunggu MariaDB siap menerima koneksi..."
ready=0
for _ in $(seq 1 30); do
    if run_root "$DB_CLI" -u root -e "SELECT 1" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    echo "[ERROR] MariaDB tidak siap setelah 30 detik." >&2
    exit 1
fi

run_root "$DB_CLI" -u root <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

# Verifikasi: user aplikasi benar-benar bisa login ke database miliknya
if MYSQL_PWD="$DB_PASS" "$DB_CLI" -u "$DB_USER" "$DB_NAME" -e "SELECT 1" >/dev/null 2>&1; then
    echo "[SUCCESS] Database ${DB_NAME} dan user ${DB_USER} siap dipakai."
else
    echo "[ERROR] User ${DB_USER} gagal login ke database ${DB_NAME}." >&2
    exit 1
fi
