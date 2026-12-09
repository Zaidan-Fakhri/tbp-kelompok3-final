#!/usr/bin/env bash
# scripts/backup_db.sh - Backup database terenkripsi GPG secara idempoten + cron harian
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/webapp_db}"
GPG_PASSPHRASE="${BACKUP_GPG_PASSPHRASE:-}"
RETENTION_DAYS="${RETENTION_DAYS:-14}"
INSTALL_CRON="${INSTALL_CRON:-1}"

log_info()    { printf '[INFO] %s\n' "$*"; }
log_success() { printf '[SUCCESS] %s\n' "$*"; }
log_error()   { printf '[ERROR] %s\n' "$*" >&2; }

run_root() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

if [[ ! -f "${ENV_FILE}" ]]; then
  log_error "File ${ENV_FILE} tidak ditemukan. Jalankan deploy.sh terlebih dahulu."
  exit 1
fi

set -a
# shellcheck source=/dev/null
source "${ENV_FILE}"
set +a

: "${DB_NAME:?DB_NAME wajib ada di .env}"
: "${DB_USER:?DB_USER wajib ada di .env}"
: "${DB_PASS:?DB_PASS wajib ada di .env}"

command -v gpg >/dev/null 2>&1 || { log_error "Perintah gpg tidak ditemukan."; exit 1; }

if command -v mysqldump >/dev/null 2>&1; then
  DUMP_BIN="mysqldump"
elif command -v mariadb-dump >/dev/null 2>&1; then
  DUMP_BIN="mariadb-dump"
else
  log_error "mysqldump atau mariadb-dump tidak ditemukan."
  exit 1
fi

if [[ -z "${GPG_PASSPHRASE}" ]]; then
  GPG_PASSPHRASE="$(printf '%s:%s:backup-key' "${DB_NAME}" "${DB_PASS}" | sha256sum | awk '{print $1}')"
fi

run_root install -d -m 0700 "${BACKUP_DIR}"
run_root install -d -m 0750 /var/log/webapp

STAMP="$(date +%Y%m%d_%H%M%S)"
ENC_FILE="${BACKUP_DIR}/${DB_NAME}_${STAMP}.sql.gpg"
TMP_ENC="$(mktemp)"
cleanup() {
  rm -f "${TMP_ENC}"
}
trap cleanup EXIT

log_info "Melakukan dump database ${DB_NAME} dan mengenkripsi dengan GPG..."
MYSQL_PWD="${DB_PASS}" "${DUMP_BIN}" -h "${DB_HOST:-127.0.0.1}" -P "${DB_PORT:-3306}" \
  -u "${DB_USER}" --single-transaction --routines --triggers "${DB_NAME}" \
  | gpg --batch --yes --pinentry-mode loopback --symmetric --cipher-algo AES256 \
        --passphrase "${GPG_PASSPHRASE}" -o "${TMP_ENC}"

run_root install -m 0600 -o root -g root "${TMP_ENC}" "${ENC_FILE}"
log_success "Backup terenkripsi tersimpan di ${ENC_FILE}"

run_root find "${BACKUP_DIR}" -type f -name "${DB_NAME}_*.sql.gpg" -mtime "+${RETENTION_DAYS}" -delete

if [[ "${INSTALL_CRON}" == "1" ]] && [[ -d /etc/cron.d ]]; then
  CRON_FILE="/etc/cron.d/webapp-db-backup"
  CRON_LINE="0 2 * * * root bash ${REPO_ROOT}/scripts/backup_db.sh >/var/log/webapp/db_backup.log 2>&1"
  if [[ ! -f "${CRON_FILE}" ]] || ! grep -Fqx "${CRON_LINE}" "${CRON_FILE}"; then
    printf '%s\n' "${CRON_LINE}" | run_root tee "${CRON_FILE}" >/dev/null
    run_root chmod 0644 "${CRON_FILE}"
    log_success "Jadwal cron harian dipasang di ${CRON_FILE}."
  else
    log_info "Jadwal cron di ${CRON_FILE} sudah sesuai."
  fi
fi
