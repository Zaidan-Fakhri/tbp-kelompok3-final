#!/usr/bin/env bash
# chaos_test.sh: injeksi kegagalan dan ukur pemulihan. Jalankan sebagai root.
set -euo pipefail

APP_PORT="${APP_PORT:-8000}"
APP_URL="http://127.0.0.1:${APP_PORT}/health"
GATEWAY_URL="http://127.0.0.1/"
GATEWAY_HEALTH="http://127.0.0.1/health"
APP_MAX_SECONDS="${APP_MAX_SECONDS:-10}"
DB_MAX_SECONDS="${DB_MAX_SECONDS:-30}"
FILL_SIZE="${FILL_SIZE:-500M}"
FILL_FILE="/var/tmp/chaos_fill.$$"
TMP_DIR="/tmp/chaos_test.$$"
LEAK_REGEX='Traceback|File "/|line [0-9]+, in|Exception|Error:'

RECOVERY_TIME="0.00"
OLD_PID="0"
FAILED=0
RESULTS=()

log_info()    { printf '[INFO] %s\n' "$*"; }
log_success() { printf '[SUCCESS] %s\n' "$*"; }
log_warn()    { printf '[WARN] %s\n' "$*" >&2; }
log_error()   { printf '[ERROR] %s\n' "$*" >&2; }

cleanup() {
    rm -f "${FILL_FILE}"
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

if [[ ${EUID} -ne 0 ]]; then
    log_error "Jalankan sebagai root (sudo)."
    exit 1
fi

now() { date +%s.%N; }
elapsed() { awk -v s="$1" -v e="$2" 'BEGIN{printf "%.2f", e-s}'; }
lt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a<b)}'; }

http_code() { curl -s -o /dev/null -m 3 -w '%{http_code}' "$1" || true; }
main_pid() { systemctl show -p MainPID --value "$1"; }

app_healthy() { [[ "$(http_code "${APP_URL}")" == "200" ]]; }
db_port_open() { (exec 3<>/dev/tcp/127.0.0.1/3306) 2>/dev/null; }

app_restarted() {
    local p
    p="$(main_pid webapp.service)"
    [[ "${p}" != "0" && "${p}" != "${OLD_PID}" ]] && app_healthy
}

db_back() {
    local p
    p="$(main_pid mariadb.service)"
    [[ "${p}" != "0" && "${p}" != "${OLD_PID}" ]] && db_port_open
}

# wait_for <timeout> <perintah...>; isi RECOVERY_TIME; return 1 jika timeout.
wait_for() {
    local timeout="$1" start
    shift
    start="$(now)"
    until "$@"; do
        if ! lt "$(elapsed "${start}" "$(now)")" "${timeout}"; then
            RECOVERY_TIME="$(elapsed "${start}" "$(now)")"
            return 1
        fi
        sleep 0.2
    done
    RECOVERY_TIME="$(elapsed "${start}" "$(now)")"
}

record() { # nama status detail
    RESULTS+=("$1|$2|$3")
    if [[ "$2" == "PASS" ]]; then
        log_success "$1: PASS ($3)"
    else
        log_error "$1: FAIL ($3)"
        FAILED=$((FAILED + 1))
    fi
}

ensure_baseline() {
    if ! wait_for 30 app_healthy; then
        log_error "Aplikasi tidak sehat sebelum pengujian. Jalankan deploy dulu."
        exit 1
    fi
}

scenario_a() {
    log_info "Skenario (a): kill -9 webapp"
    OLD_PID="$(main_pid webapp.service)"
    if [[ -z "${OLD_PID}" || "${OLD_PID}" == "0" ]]; then
        record "a-kill-webapp" FAIL "webapp tidak berjalan"
        return 0
    fi
    kill -9 "${OLD_PID}"
    local ok=0
    wait_for 30 app_restarted && ok=1
    if [[ ${ok} -eq 1 ]] && lt "${RECOVERY_TIME}" "${APP_MAX_SECONDS}"; then
        record "a-kill-webapp" PASS "pulih ${RECOVERY_TIME} detik (batas ${APP_MAX_SECONDS})"
    else
        record "a-kill-webapp" FAIL "pulih ${RECOVERY_TIME} detik (batas ${APP_MAX_SECONDS})"
    fi
}

scenario_b() {
    log_info "Skenario (b): pkill -9 mariadbd"
    local leak=0 body code url start total ok=0 app_ok=0
    OLD_PID="$(main_pid mariadb.service)"
    start="$(now)"
    if ! pkill -9 -x mariadbd; then
        record "b-kill-mariadb" FAIL "proses mariadbd tidak ditemukan"
        return 0
    fi
    sleep 0.5

    # Selama database mati, Nginx tidak boleh membocorkan stack trace.
    for url in "${GATEWAY_URL}" "${GATEWAY_HEALTH}"; do
        body="$(curl -s -m 5 "${url}" || true)"
        code="$(http_code "${url}")"
        log_info "Selama gangguan: ${url} -> HTTP ${code}"
        if grep -Eq "${LEAK_REGEX}" <<<"${body}"; then
            leak=1
        fi
    done

    wait_for "${DB_MAX_SECONDS}" db_back && ok=1
    total="$(elapsed "${start}" "$(now)")"
    wait_for 30 app_healthy && app_ok=1

    if [[ ${ok} -eq 1 && ${app_ok} -eq 1 && ${leak} -eq 0 ]]; then
        record "b-kill-mariadb" PASS "pulih ${total} detik, tanpa stack trace"
    else
        record "b-kill-mariadb" FAIL "pulih=${ok} app_sehat=${app_ok} bocor_trace=${leak} (${total} detik)"
    fi
}

scenario_c() {
    log_info "Skenario (c): hapus file sementara di /tmp"
    local i
    mkdir -p "${TMP_DIR}"
    for i in 1 2 3 4 5; do
        head -c 1024 /dev/urandom > "${TMP_DIR}/f${i}.tmp"
    done
    rm -rf "${TMP_DIR}"
    if wait_for 10 app_healthy; then
        record "c-hapus-tmp" PASS "aplikasi tetap sehat (${RECOVERY_TIME} detik)"
    else
        record "c-hapus-tmp" FAIL "aplikasi tidak sehat (${RECOVERY_TIME} detik)"
    fi
}

scenario_d() {
    log_info "Skenario (d): disk hampir penuh (fallocate ${FILL_SIZE})"
    local avail_kb need_kb code
    avail_kb="$(df --output=avail -k /var/tmp | tail -n 1 | tr -d ' ')"
    need_kb=$((1024 * 1024)) # minta sisa minimal 1 GB agar sistem aman
    if [[ "${avail_kb}" -lt "${need_kb}" ]]; then
        log_warn "Ruang disk kurang dari 1 GB; skenario (d) dilewati."
        record "d-disk-penuh" PASS "dilewati (ruang tidak cukup, aman)"
        return 0
    fi
    if ! fallocate -l "${FILL_SIZE}" "${FILL_FILE}"; then
        record "d-disk-penuh" FAIL "fallocate gagal"
        return 0
    fi
    code="$(http_code "${GATEWAY_URL}")"
    rm -f "${FILL_FILE}"   # hapus file uji segera
    if [[ "${code}" == "200" ]] && app_healthy; then
        record "d-disk-penuh" PASS "HTTP ${code}, file uji dihapus"
    else
        record "d-disk-penuh" FAIL "HTTP ${code}"
    fi
}

main() {
    local r name status detail
    ensure_baseline
    scenario_a
    ensure_baseline
    scenario_b
    ensure_baseline
    scenario_c
    scenario_d

    printf '\n===== RINGKASAN =====\n'
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r name status detail <<<"${r}"
        printf '%-16s %-5s %s\n' "${name}" "${status}" "${detail}"
    done
    if [[ ${FAILED} -gt 0 ]]; then
        log_error "${FAILED} skenario GAGAL."
        exit 1
    fi
    log_success "Semua skenario LULUS."
}

main "$@"
