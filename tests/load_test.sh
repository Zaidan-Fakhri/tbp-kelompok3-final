#!/usr/bin/env bash
set -euo pipefail

TARGET_URL="${1:-http://127.0.0.1:8080/}"
REQUESTS="${2:-5000}"
CONCURRENCY="${3:-100}"
LOG_DIR="${4:-/tmp/uk5_load_test}"

mkdir -p "$LOG_DIR"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
RAW_LOG="${LOG_DIR}/ab_raw_${TIMESTAMP}.txt"
SUMMARY_LOG="${LOG_DIR}/ab_summary_${TIMESTAMP}.txt"

if ! command -v ab >/dev/null 2>&1; then
  echo "[ERROR] Perintah 'ab' (apache2-utils / httpd-tools) tidak ditemukan." >&2
  exit 1
fi

echo "[INFO] Menjalankan ApacheBench: URL=${TARGET_URL}, -n ${REQUESTS}, -c ${CONCURRENCY}"
ab -n "$REQUESTS" -c "$CONCURRENCY" "$TARGET_URL" > "$RAW_LOG" 2>&1 || true

{
  echo "=== RINGKASAN LOAD TEST ==="
  echo "Waktu          : $(date -Iseconds)"
  echo "Target URL     : $TARGET_URL"
  echo "Total Requests : $REQUESTS"
  echo "Concurrency    : $CONCURRENCY"
  echo "--- Metrik Utama ---"
  grep -E "Server Software:|Document Path:|Concurrency Level:|Time taken for tests:|Complete requests:|Failed requests:|Requests per second:|Time per request:|Transfer rate:|50%|90%|95%|99%|100%" "$RAW_LOG" || true
  echo "=== LOG LENGKAP: $RAW_LOG ==="
} | tee "$SUMMARY_LOG"

echo "[OK] Hasil load test tersimpan di: $SUMMARY_LOG"
