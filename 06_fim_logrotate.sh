#!/usr/bin/env bash
# =============================================================================
# scripts/06_fim_logrotate.sh
# FIM (File Integrity Monitoring) & Logrotate setup
# =============================================================================
set -euo pipefail

BASELINE_DIR="/var/log/fim"
BASELINE_FILE="$BASELINE_DIR/baseline_sha256.txt"
CHECK_SCRIPT="/usr/local/bin/check_integrity.sh"

sudo mkdir -p "$BASELINE_DIR"

# 1. Membuat baseline sha256 untuk direktori /etc
echo "[*] Membuat baseline SHA256..."
sudo find /etc -type f 2>/dev/null | sort | xargs sudo sha256sum > "$BASELINE_FILE"

# 2. Membuat skrip check_integrity.sh
sudo tee "$CHECK_SCRIPT" > /dev/null << 'EOF'
#!/bin/bash
BASELINE_DIR="/var/log/fim"
BASELINE_FILE="$BASELINE_DIR/baseline_sha256.txt"
LOG_FILE="$BASELINE_DIR/integrity_audit.log"

if [ ! -f "$BASELINE_FILE" ]; then
    echo "$(date): Baseline tidak ditemukan!" >> "$LOG_FILE"
    exit 1
fi

sudo sha256sum -c "$BASELINE_FILE" --quiet 2>> "$LOG_FILE"
EOF

sudo chmod +x "$CHECK_SCRIPT"

# 3. Menambahkan cron job per jam
CRON_JOB="0 * * * * $CHECK_SCRIPT"
(crontab -l 2>/dev/null | grep -F -q "$CHECK_SCRIPT") || (crontab -l 2>/dev/null; echo "$CRON_JOB") | crontab -

# 4. Konfigurasi Logrotate (30 hari)
sudo tee /etc/logrotate.d/milestone3-app > /dev/null << 'EOF'
/var/log/app/*.log {
    daily
    rotate 30
    compress
    delaycompress
    missingok
    notifempty
    create 640 root root
}
EOF

echo "Modul FIM dan Logrotate berhasil dikonfigurasi."
