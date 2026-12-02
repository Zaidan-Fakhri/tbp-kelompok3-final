#!/usr/bin/env bash
# tests/replication_audit.sh - Replication Audit untuk repositori tim lain.
# Pemakaian: bash tests/replication_audit.sh [folder-repo-target] [skrip-deploy]
# Contoh   : bash tests/replication_audit.sh ~/tbp-kelompok-02 deploy.sh
set -uo pipefail

TARGET="${1:-.}"
DEPLOY="${2:-deploy.sh}"
LOG="replication_audit_$(date +%Y%m%d_%H%M%S).log"

cd "$TARGET" || { echo "[ERROR] Folder $TARGET tidak ditemukan" >&2; exit 1; }
[ -f "$DEPLOY" ] || { echo "[ERROR] $DEPLOY tidak ada di $(pwd)" >&2; exit 1; }

echo "=== REPLICATION AUDIT: $(pwd) ===" | tee "$LOG"
echo "Mulai: $(date)" | tee -a "$LOG"

# Cek apakah sudo meminta password (dihitung sebagai intervensi manual)
if [ "$(id -u)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
  echo "[TEMUAN] sudo meminta password: pengujian otomatis tanpa input tidak mungkin." | tee -a "$LOG"
  echo "         Jalankan audit ini dengan: sudo bash tests/replication_audit.sh ..." | tee -a "$LOG"
fi

run_once() {
  local n="$1" start rc
  start=$SECONDS
  # stdin dialihkan ke /dev/null: jika skrip menunggu input keyboard, ia akan gagal/EOF
  timeout 600 sudo bash "./$DEPLOY" </dev/null >>"$LOG" 2>&1
  rc=$?
  echo "Run $n: exit code=$rc, durasi=$((SECONDS - start)) detik" | tee -a "$LOG"
  eval "RC$n=$rc; DUR$n=$((SECONDS - start))"
}

run_once 1
run_once 2

echo "" | tee -a "$LOG"
echo "=== RINGKASAN ===" | tee -a "$LOG"
echo "Zero prompt / exit code 0 (run 1) : $([ "$RC1" -eq 0 ] && echo LULUS || echo GAGAL)" | tee -a "$LOG"
echo "Idempoten / exit code 0 (run 2)   : $([ "$RC2" -eq 0 ] && echo LULUS || echo GAGAL)" | tee -a "$LOG"
echo "Durasi run 1 < 300 detik          : $([ "$DUR1" -lt 300 ] && echo LULUS || echo GAGAL) (${DUR1}s)" | tee -a "$LOG"
echo "Log lengkap: $LOG" | tee -a "$LOG"
[ "$RC1" -eq 0 ] && [ "$RC2" -eq 0 ]
