#!/usr/bin/env bash
# tests/demo_chaos.sh - Demo chaos resilience, pemulihan cepat, systemd security & nmap self-scan
set -euo pipefail
IFS=$'\n\t'

APP_PORT="${APP_PORT:-8000}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:${APP_PORT}/health}"
GATEWAY_URL="${GATEWAY_URL:-http://127.0.0.1/}"
MAX_RECOVERY_SEC="${MAX_RECOVERY_SEC:-2.0}"

log_info()    { printf '[INFO] %s\n' "$*"; }
log_success() { printf '[SUCCESS] %s\n' "$*"; }
log_warn()    { printf '[WARN] %s\n' "$*" >&2; }
log_error()   { printf '[ERROR] %s\n' "$*" >&2; }

if [[ "${EUID}" -ne 0 ]]; then
  log_error "Jalankan sebagai root (sudo bash tests/demo_chaos.sh)."
  exit 1
fi

now_s() { date +%s.%N; }
diff_s() { awk -v s="$1" -v e="$2" 'BEGIN{printf "%.3f", e - s}'; }
is_lt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a < b)}'; }

log_info "1. Menjalankan traffic latar belakang (curl loop)..."
STOP_LOAD=0
trap 'STOP_LOAD=1; wait 2>/dev/null || true' EXIT
(
  while [[ "${STOP_LOAD}" -eq 0 ]]; do
    curl -s -o /dev/null -m 2 "${GATEWAY_URL}" || true
    sleep 0.05
  done
) &
LOAD_PID=$!

OLD_PID="$(systemctl show -p MainPID --value webapp.service)"
if [[ -z "${OLD_PID}" || "${OLD_PID}" == "0" ]]; then
  log_error "webapp.service tidak memiliki MainPID aktif."
  exit 1
fi

log_info "2. Mengirim SIGKILL (kill -9) ke PID ${OLD_PID} (webapp)..."
START_TS="$(now_s)"
kill -9 "${OLD_PID}"

RECOVERED=0
REC_TIME="0.000"
for _ in $(seq 1 100); do
  NEW_PID="$(systemctl show -p MainPID --value webapp.service)"
  CODE="$(curl -s -o /dev/null -m 1 -w '%{http_code}' "${HEALTH_URL}" || true)"
  if [[ -n "${NEW_PID}" && "${NEW_PID}" != "0" && "${NEW_PID}" != "${OLD_PID}" && "${CODE}" == "200" ]]; then
    REC_TIME="$(diff_s "${START_TS}" "$(now_s)")"
    RECOVERED=1
    break
  fi
  sleep 0.05
done

STOP_LOAD=1
wait "${LOAD_PID}" 2>/dev/null || true

if [[ "${RECOVERED}" -eq 1 ]]; then
  log_info "PID baru: ${NEW_PID}, waktu pemulihan: ${REC_TIME}s (target < ${MAX_RECOVERY_SEC}s)"
  if is_lt "${REC_TIME}" "${MAX_RECOVERY_SEC}"; then
    log_success "Pemulihan webapp di bawah ${MAX_RECOVERY_SEC} detik (${REC_TIME}s)."
  else
    log_warn "Pulih dalam ${REC_TIME}s (melewati target ${MAX_RECOVERY_SEC}s, tetap aktif)."
  fi
else
  log_error "webapp tidak pulih dalam batas waktu."
  exit 1
fi

echo ""
echo "=== systemctl status webapp.service (ringkas) ==="
systemctl status webapp.service --no-pager -l | head -n 20 || true

echo ""
echo "=== journalctl -u webapp.service (15 baris terakhir) ==="
journalctl -u webapp.service -n 15 --no-pager || true

echo ""
echo "=== curl /health ==="
curl -i -s -m 5 "${HEALTH_URL}" || true
printf '\n'

if command -v systemd-analyze >/dev/null 2>&1; then
  echo ""
  echo "=== systemd-analyze security webapp.service ==="
  systemd-analyze security webapp.service --no-pager | tail -n 15 || true
fi

if command -v nmap >/dev/null 2>&1; then
  TARGET_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
  if [[ -n "${TARGET_IP:-}" ]]; then
    echo ""
    echo "=== nmap self-scan ${TARGET_IP} ==="
    nmap -Pn -p 22,80,443,3306,8000 "${TARGET_IP}" || true
  fi
fi

log_success "Demo chaos selesai."
