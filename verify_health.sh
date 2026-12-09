#!/usr/bin/env bash
# verify_health.sh - wrapper standar penguji untuk health_check.sh
# Pemakaian: sudo ./tests/verify_health.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

HEALTH=""
for c in "${REPO_ROOT}/health_check.sh" "${REPO_ROOT}/scripts/health_check.sh" "${SCRIPT_DIR}/health_check.sh"; do
  [[ -f "${c}" ]] && { HEALTH="${c}"; break; }
done
if [[ -z "${HEALTH}" ]]; then
  echo "[verify_health] ERROR: health_check.sh tidak ditemukan" >&2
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
