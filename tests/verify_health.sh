#!/usr/bin/env bash
# tests/verify_health.sh - Wrapper standar penguji untuk tests/health_check.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
HEALTH="${REPO_ROOT}/tests/health_check.sh"

if [[ ! -f "${HEALTH}" ]]; then
  echo "[verify_health] ERROR: tests/health_check.sh tidak ditemukan" >&2
  exit 1
fi

echo "[verify_health] menjalankan ${HEALTH}"
set +e
bash "${HEALTH}" </dev/null
RC=$?
set -e

if (( RC == 0 )); then
  echo "[verify_health] HEALTHY (exit 0)"
else
  echo "[verify_health] UNHEALTHY (exit ${RC})" >&2
fi
exit "${RC}"
