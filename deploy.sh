#!/usr/bin/env bash
# Versi: Milestone 3 - Kelompok 3
# deploy.sh - Master Idempotent Installer
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

error_handler() {
  local line_no=$1
  local last_command=$2
  echo "[CRITICAL ERROR] Perintah '$last_command' gagal di baris $line_no!" >&2
  exit 1
}

trap 'error_handler $LINENO "$BASH_COMMAND"' ERR
trap 'echo "[INFO] Skrip dibatalkan oleh pengguna."; exit 130' INT TERM

echo "[INFO] Memulai deployment..."

# 1. Deteksi distro
if [ -f /etc/os-release ]; then
  . /etc/os-release
  OS_ID=$ID
else
  echo "[ERROR] OS tidak dikenali!" >&2
  exit 1
fi

case "$OS_ID" in
  rhel|rocky|almalinux|centos|fedora)
    echo "[INFO] Terdeteksi keluarga RHEL: $OS_ID"
    ;;
  ubuntu|debian)
    echo "[INFO] Terdeteksi keluarga Debian: $OS_ID"
    ;;
  *)
    echo "[ERROR] Distro $OS_ID belum didukung!" >&2
    exit 1
    ;;
esac

export OS_ID
export DEPLOY_ROOT="$SCRIPT_DIR"

# 2. Daftar modul (urutan penting)
# REQUIRED: wajib ada, deployment berhenti jika hilang.
REQUIRED_MODULES=(
  "scripts/01_setup_users.sh"
  "scripts/02_install_deps.sh"
  "scripts/03_configure_sec.sh"
  "scripts/04_deploy_services.sh"
)
# OPTIONAL: modul Milestone 3, dilewati dengan peringatan jika belum ada.
# 05 = isolasi jaringan dan database, 06 = FIM dan logrotate (HARUS paling akhir,
# agar baseline hash dibuat setelah semua konfigurasi selesai).
# Pindahkan keduanya ke REQUIRED_MODULES setelah merge ke main.
OPTIONAL_MODULES=(
  "scripts/05_network_isolation.sh"
  "scripts/06_fim_logrotate.sh"
)

run_module() {
  local module="$SCRIPT_DIR/$1"
  echo "[INFO] Menjalankan $(basename "$module") ..."
  bash "$module"
}

for rel in "${REQUIRED_MODULES[@]}"; do
  if [ ! -f "$SCRIPT_DIR/$rel" ]; then
    echo "[ERROR] Modul wajib tidak ditemukan: $rel" >&2
    exit 1
  fi
  run_module "$rel"
done

for rel in "${OPTIONAL_MODULES[@]}"; do
  if [ -f "$SCRIPT_DIR/$rel" ]; then
    run_module "$rel"
  else
    echo "[WARN] Modul opsional belum ada, dilewati: $rel"
  fi
done

echo "[INFO] Durasi total: ${SECONDS} detik"
echo "[SUCCESS] Deployment selesai."
