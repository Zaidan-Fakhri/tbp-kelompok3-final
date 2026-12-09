#!/usr/bin/env bash
# release.sh - cek sanitasi lalu beri tag v1.0.0-final (jalankan di laptop, bukan di VM)
set -Eeuo pipefail
TAG="v1.0.0-final"

if git ls-files --error-unmatch .env >/dev/null 2>&1; then
  echo "ERROR: .env ter-track di git. Jalankan: git rm --cached .env" >&2; exit 1
fi
grep -qE '^\.env$' .gitignore || { echo "ERROR: .env belum ada di .gitignore" >&2; exit 1; }
if [[ -n "$(git status --porcelain)" ]]; then
  echo "ERROR: working tree belum bersih, commit dulu." >&2; exit 1
fi
git tag -a "${TAG}" -m "Release ${TAG}: Final UK5 Kelompok 3"
git push origin main "${TAG}"
echo "Tag ${TAG} terkirim."
