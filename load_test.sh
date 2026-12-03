#!/usr/bin/env bash
# load_test.sh: ab -n 5000 -c 100 ke http://127.0.0.1/
set -euo pipefail

TARGET="${TARGET:-http://127.0.0.1/}"
REQUESTS=5000
CONCURRENCY=100

log_info()    { printf '[INFO] %s\n' "$*"; }
log_success() { printf '[SUCCESS] %s\n' "$*"; }
log_warn()    { printf '[WARN] %s\n' "$*" >&2; }
log_error()   { printf '[ERROR] %s\n' "$*" >&2; }

OUT="$(mktemp)"
trap 'rm -f "${OUT}"' EXIT

if ! command -v ab >/dev/null 2>&1; then
    log_error "ab tidak ditemukan. Ubuntu: sudo apt install -y apache2-utils | Alma: sudo dnf install -y httpd-tools"
    exit 1
fi

code="$(curl -s -o /dev/null -m 3 -w '%{http_code}' "${TARGET}" || true)"
if [[ "${code}" != "200" ]]; then
    log_error "Target ${TARGET} mengembalikan HTTP ${code}; load test dibatalkan."
    exit 1
fi

log_info "Menjalankan: ab -n ${REQUESTS} -c ${CONCURRENCY} ${TARGET}"
if ! ab -n "${REQUESTS}" -c "${CONCURRENCY}" "${TARGET}" > "${OUT}" 2>&1; then
    log_error "ab gagal dijalankan:"
    cat "${OUT}" >&2
    exit 1
fi

rps="$(awk '/^Requests per second/ {print $4}' "${OUT}")"
tpr_mean="$(awk '/^Time per request/ && /\(mean\)$/ {print $4}' "${OUT}")"
tpr_all="$(awk '/^Time per request/ && /across all/ {print $4}' "${OUT}")"
failed="$(awk '/^Failed requests/ {print $3}' "${OUT}")"

printf '\n===== HASIL LOAD TEST =====\n'
printf 'Requests per second          : %s #/sec\n' "${rps:-n/a}"
printf 'Time per request (mean)      : %s ms\n' "${tpr_mean:-n/a}"
printf 'Time per request (all conc.) : %s ms\n' "${tpr_all:-n/a}"
printf 'Failed requests              : %s\n' "${failed:-n/a}"

if [[ "${failed:-1}" != "0" ]]; then
    log_warn "Ada request gagal: ${failed:-tidak diketahui}."
else
    log_success "Load test selesai tanpa request gagal."
fi
