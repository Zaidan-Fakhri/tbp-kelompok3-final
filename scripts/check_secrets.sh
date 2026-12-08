#!/usr/bin/env bash
# scripts/check_secrets.sh - Sanitasi secrets sebelum handover (tag v1.0.0-final)
# Memeriksa: .gitignore, berkas sensitif yang dilacak, working tree, dan SELURUH riwayat git.
# Pemakaian (dari root repo): bash scripts/check_secrets.sh
# Exit code 0 = bersih, 1 = ada temuan.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || { echo "[FAIL] bukan repo git"; exit 2; }

FOUND=0
bad()  { echo "[FAIL] $*"; FOUND=1; }
good() { echo "[PASS] $*"; }
info() { echo "[INFO] $*"; }

# Pola nilai rahasia; placeholder umum dikecualikan di tahap berikutnya
SECRET_RE='(DB_PASS|DB_PASSWORD|PASSWORD|PASSWD|SECRET|TOKEN|API_KEY)[A-Za-z_]*[[:space:]]*[=:][[:space:]]*["'"'"']?[^[:space:]"'"'"'$<{(`]{4,}'
KEY_RE='-----BEGIN ([A-Z]+ )?PRIVATE KEY-----|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}'
PLACEHOLDER_RE='changeme|change_me|example|your[-_]|xxxx|placeholder|ganti|isi_|\[ISI|<[a-z_-]+>|\$\{?[A-Z_]+'
SKIP_FILES=':(exclude)scripts/check_secrets.sh :(exclude)*.pdf'

info "1/4 Memeriksa .gitignore"
if git check-ignore -q .env 2>/dev/null; then good ".env diabaikan oleh .gitignore"; else bad ".env TIDAK ada di .gitignore"; fi

info "2/4 Berkas sensitif yang sedang dilacak"
TRACKED=$(git ls-files | grep -E '(^|/)\.env$|\.pem$|\.key$|id_(rsa|ed25519|ecdsa)$|\.p12$|\.sql(\.gpg)?$|\.gpg$' || true)
if [[ -n "$TRACKED" ]]; then bad "Berkas sensitif dilacak git:"; echo "$TRACKED" | sed 's/^/        /'; else good "Tidak ada .env/kunci/dump yang dilacak"; fi

info "3/4 Memindai working tree"
HITS=$(git grep -nIE "$SECRET_RE|$KEY_RE" -- . $SKIP_FILES 2>/dev/null | grep -viE "$PLACEHOLDER_RE" || true)
if [[ -n "$HITS" ]]; then bad "Kandidat rahasia di working tree (periksa manual):"; echo "$HITS" | sed 's/^/        /' | head -30; else good "Working tree bersih"; fi

info "4/4 Memindai seluruh riwayat git (semua branch)"
HHITS=""
while read -r rev; do
  [[ -z "$rev" ]] && continue
  # shellcheck disable=SC2086
  OUT=$(git grep -nIE "$SECRET_RE|$KEY_RE" "$rev" -- . $SKIP_FILES 2>/dev/null | grep -viE "$PLACEHOLDER_RE" || true)
  [[ -n "$OUT" ]] && HHITS+="$(echo "$OUT" | sed -E "s/^([0-9a-f]{7})[0-9a-f]*:/\1:/")"$'\n'
done < <(git rev-list --all)
HHITS=$(echo "$HHITS" | grep -E '^[0-9a-f]{7}:' | sort -u || true)
HFILES=$(git log --all --name-only --pretty=format: | grep -E '(^|/)\.env$|\.pem$|id_(rsa|ed25519)$' | sort -u || true)
if [[ -n "$HHITS" || -n "$HFILES" ]]; then
  bad "Ada jejak rahasia di RIWAYAT git:"
  [[ -n "$HFILES" ]] && echo "$HFILES" | sed 's/^/        berkas pernah di-commit: /'
  [[ -n "$HHITS" ]] && echo "$HHITS" | head -30 | sed 's/^/        /'
  cat <<'MSG'

Langkah perbaikan (urutan penting):
  1. GANTI/ROTASI semua kredensial yang terlihat (anggap sudah bocor, repo bersifat public).
  2. Koordinasi dengan seluruh anggota, lalu bersihkan riwayat (git filter-repo atau BFG) dan force-push.
  3. Jalankan ulang skrip ini sampai bersih, BARU beri tag v1.0.0-final.
MSG
else
  good "Riwayat git bersih dari pola rahasia"
fi

echo
if [[ $FOUND -eq 0 ]]; then echo "[PASS] Sanitasi selesai: aman untuk tag v1.0.0-final."; else echo "[FAIL] Ada temuan. Perbaiki sebelum handover."; fi
exit $FOUND
