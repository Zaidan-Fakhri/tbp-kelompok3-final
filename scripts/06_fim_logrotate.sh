#!/usr/bin/env bash
# scripts/06_fim_logrotate.sh
# File Integrity Monitoring (baseline SHA-256 + pengecekan per jam) dan logrotate.
# Idempoten: baseline dibuat ulang tiap deploy (kondisi sah terbaru), file lain
# hanya ditulis jika isinya berbeda. Harus dijalankan PALING AKHIR oleh deploy.sh.
set -euo pipefail
set -o errtrace

on_error() {
    echo "[CRITICAL ERROR] Perintah '$2' gagal di baris $1!" >&2
    exit 1
}
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

info() { printf '[INFO] %s\n' "$*"; }
ok()   { printf '[SUCCESS] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }

run_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

BASELINE="${FIM_BASELINE:-/var/log/sys_baseline.sha256}"
CHECK_SCRIPT="${FIM_CHECK_SCRIPT:-/usr/local/bin/check_integrity.sh}"
CRON_FILE="${FIM_CRON_FILE:-/etc/cron.d/webapp-fim}"
LOGROTATE_FILE="${FIM_LOGROTATE_FILE:-/etc/logrotate.d/stack}"

# Berkas kritis yang dipantau (hanya yang benar-benar ada)
CANDIDATES=(
    /etc/passwd
    /etc/shadow
    /etc/ssh/sshd_config
    /etc/nginx/nginx.conf
    /etc/nginx/conf.d/webapp.conf
    /etc/systemd/system/webapp.service
)
FILES=()
for f in "${CANDIDATES[@]}"; do
    if run_root test -f "$f"; then
        FILES+=("$f")
    else
        warn "Berkas tidak ada, tidak dipantau: $f"
    fi
done
if [ "${#FILES[@]}" -eq 0 ]; then
    echo "[ERROR] Tidak ada berkas yang bisa dipantau." >&2
    exit 1
fi

# Tulis file hanya jika isinya berbeda. Isi dibaca dari stdin.
write_if_different() {
    local dst="$1" mode="$2" tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if run_root test -f "$dst" && run_root cmp -s "$tmp" "$dst"; then
        info "$(basename "$dst") sudah sesuai"
        rm -f "$tmp"
        return 0
    fi
    run_root install -D -m "$mode" -o root -g root "$tmp" "$dst"
    rm -f "$tmp"
    ok "$(basename "$dst") dipasang/diperbarui di $dst"
}

# 1. Skrip verifikasi integritas
write_if_different "$CHECK_SCRIPT" 0755 << SCRIPT
#!/usr/bin/env bash
# check_integrity.sh - dijalankan root via cron. Alert dikirim ke syslog (auth.alert).
BASELINE="$BASELINE"
if [ ! -f "\$BASELINE" ]; then
    logger -p auth.alert -t fim "[SECURITY ALERT] Baseline integritas tidak ditemukan: \$BASELINE"
    exit 2
fi
if ! sha256sum --status -c "\$BASELINE" 2>/dev/null; then
    changed="\$(sha256sum -c "\$BASELINE" 2>/dev/null | grep -v ': OK\$' | tr '\n' ' ')"
    logger -p auth.alert -t fim "[SECURITY ALERT] Perubahan file konfigurasi ilegal terdeteksi! \$changed"
    if command -v mail >/dev/null 2>&1; then
        echo "TAMPERING DETECTED: \$changed" | mail -s "ALERT" root || true
    fi
    exit 1
fi
exit 0
SCRIPT

# 2. Baseline dibuat ulang setelah semua konfigurasi deploy selesai
run_root sha256sum "${FILES[@]}" | run_root tee "$BASELINE" > /dev/null
run_root chmod 0600 "$BASELINE"
ok "Baseline SHA-256 dibuat untuk ${#FILES[@]} berkas di $BASELINE"

# 3. Jadwal per jam (root, lewat /etc/cron.d)
write_if_different "$CRON_FILE" 0644 << CRON
# Pengecekan integritas file konfigurasi setiap jam
0 * * * * root $CHECK_SCRIPT
CRON

# 4. Logrotate 30 hari
write_if_different "$LOGROTATE_FILE" 0644 << 'LOGROTATE'
/var/log/webapp/*.log {
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 0640 webapp webapp
}

/var/log/nginx/*.log {
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 0640 nginx root
    sharedscripts
    postrotate
        /usr/bin/systemctl reload nginx.service >/dev/null 2>&1 || true
    endscript
}
LOGROTATE

if command -v logrotate >/dev/null 2>&1; then
    if run_root logrotate -d "$LOGROTATE_FILE" >/dev/null 2>&1; then
        ok "Konfigurasi logrotate valid"
    else
        warn "logrotate -d melaporkan masalah pada $LOGROTATE_FILE"
    fi
else
    warn "logrotate belum terpasang; konfigurasi tersimpan tetapi belum tervalidasi"
fi

# 5. Verifikasi: pengecekan pertama harus lolos
if run_root "$CHECK_SCRIPT"; then
    ok "FIM aktif: check_integrity.sh lolos terhadap baseline"
else
    echo "[ERROR] check_integrity.sh gagal tepat setelah baseline dibuat." >&2
    exit 1
fi
