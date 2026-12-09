#!/usr/bin/env bash
# scripts/deploy_all.sh - Wrapper deployment final UK5 (mendukung --env=production)
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TIME_LIMIT=300
APP_ENV="production"

TMP_FILES=()
cleanup() {
  local rc=$?
  for f in "${TMP_FILES[@]:-}"; do
    [[ -n "${f}" && -e "${f}" ]] && rm -rf -- "${f}"
  done
  exit "${rc}"
}
trap cleanup EXIT INT TERM

log() { printf '[deploy_all %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

for arg in "$@"; do
  case "${arg}" in
    --env=*) APP_ENV="${arg#--env=}" ;;
    -h|--help) echo "Usage: sudo $0 [--env=production]"; exit 0 ;;
    *) die "argumen tidak dikenal: ${arg}" ;;
  esac
done

[[ "${APP_ENV}" == "production" ]] || die "hanya --env=production yang didukung (dapat: ${APP_ENV})"
[[ "${EUID}" -eq 0 ]] || die "jalankan dengan sudo: sudo $0 --env=production"

DEPLOY="${REPO_ROOT}/deploy.sh"
[[ -f "${DEPLOY}" ]] || die "deploy.sh tidak ditemukan di ${REPO_ROOT}"

export APP_ENV
export DEPLOY_ENV="${APP_ENV}"
export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

LOG_FILE="$(mktemp /tmp/deploy_all.XXXXXX.log)"
TMP_FILES+=("${LOG_FILE}")

log "mulai deploy (env=${APP_ENV}) via ${DEPLOY}"
START=$(date +%s)

cd "${REPO_ROOT}"
set +e
bash "${DEPLOY}" </dev/null 2>&1 | tee "${LOG_FILE}"
RC=${PIPESTATUS[0]}
set -e

ELAPSED=$(( $(date +%s) - START ))
log "selesai: exit code ${RC}, durasi ${ELAPSED}s"

if (( RC != 0 )); then
  log "deploy GAGAL (exit ${RC})" >&2
  exit "${RC}"
fi
if (( ELAPSED > TIME_LIMIT )); then
  log "PERINGATAN: durasi ${ELAPSED}s melebihi batas ${TIME_LIMIT}s" >&2
fi
log "OK"
exit 0
