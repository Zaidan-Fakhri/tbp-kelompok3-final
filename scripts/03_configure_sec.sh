#!/usr/bin/env bash
# =============================================================================
# scripts/03_configure_sec.sh
# Konfigurasi keamanan: firewall, SELinux, pembatasan bind-address MariaDB,
# mematikan layanan lawas, izin file sensitif, dan penguncian akun sistem.
# =============================================================================
set -euo pipefail
set -o errtrace
IFS=$'\n\t'

info() { printf '[INFO] %s\n' "$*"; }
ok()   { printf '[SUCCESS] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }

run() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  else
    sudo "$@"
  fi
}

DEPLOY_ROOT="${DEPLOY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if [ -z "${OS_ID:-}" ] && [ -f /etc/os-release ]; then
  OS_ID="$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')"
fi
: "${OS_ID:?OS_ID tidak terdefinisi dan /etc/os-release tidak ditemukan}"

configure_firewall_rhel() {
  if ! command -v firewall-cmd >/dev/null 2>&1; then
    run dnf install -y firewalld
  fi
  run systemctl enable --now firewalld
  if run firewall-cmd --permanent --query-service=http >/dev/null 2>&1; then
    info "Layanan HTTP sudah diizinkan di konfigurasi permanen."
  else
    run firewall-cmd --permanent --add-service=http >/dev/null
    run firewall-cmd --reload >/dev/null
    ok "Layanan HTTP diizinkan di firewalld."
  fi
}

configure_selinux() {
  if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" != "Disabled" ]; then
    run setsebool -P httpd_can_network_connect 1
  fi
}

configure_firewall_debian() {
  if command -v ufw >/dev/null 2>&1; then
    run ufw allow OpenSSH
    run ufw allow 'Nginx HTTP'
    run ufw --force enable
  fi
}

configure_db_bind() {
  local want="127.0.0.1"
  local cnf="${DB_CNF:-}"
  if [ -z "$cnf" ]; then
    case "$OS_ID" in
      rhel|rocky|almalinux|fedora) cnf="/etc/my.cnf.d/mariadb-server.cnf" ;;
      ubuntu|debian)               cnf="/etc/mysql/mariadb.conf.d/50-server.cnf" ;;
    esac
  fi
  [ -f "$cnf" ] || return 0
  
  # Sudah sesuai: jangan ubah file dan jangan restart database
  if grep -Eq "^[[:space:]]*bind-address[[:space:]]*=[[:space:]]*${want}[[:space:]]*$" "$cnf"; then
    info "bind-address sudah ${want}; tidak ada perubahan."
    return 0
  fi

  if grep -Eq "^[[:space:]]*bind-address" "$cnf"; then
    run sed -i -E "s|^[[:space:]]*bind-address[[:space:]]*=.*|bind-address = ${want}|" "$cnf"
  else
    printf '\n[mysqld]\nbind-address = %s\n' "$want" | run tee -a "$cnf" >/dev/null
  fi
  ok "bind-address diatur ke ${want} di ${cnf}."
  if systemctl is-active --quiet mariadb; then
    run systemctl restart mariadb
    info "mariadb di-restart agar konfigurasi baru berlaku."
  fi
}

apply_extra_hardening() {
  # 1. Mematikan layanan lawas
  local legacy_services=("telnet" "rsh" "rexec" "tftp" "avahi-daemon")
  for svc in "${legacy_services[@]}"; do
    if systemctl list-unit-files 2>/dev/null | grep -q "^${svc}"; then
      run systemctl stop "$svc" 2>/dev/null || true
      run systemctl disable "$svc" 2>/dev/null || true
    fi
  done

  # 2. Izin file sensitif
  [ -f /etc/shadow ] && run chmod 0600 /etc/shadow
  [ -f /etc/sudoers ] && run chmod 0440 /etc/sudoers

  # 3. Mengunci akun sistem (UID < 1000 selain root)
  while IFS=: read -r username _ uid _ _ _ shell; do
    if [ "$uid" -lt 1000 ] && [ "$username" != "root" ]; then
      run usermod -L "$username" 2>/dev/null || true
      if [ "$shell" != "/usr/sbin/nologin" ] && [ "$shell" != "/bin/false" ]; then
        run usermod -s /usr/sbin/nologin "$username" 2>/dev/null || true
      fi
    fi
  done < /etc/passwd
}

main() {
  case "$OS_ID" in
    rhel|rocky|almalinux|fedora) configure_firewall_rhel; configure_selinux ;;
    ubuntu|debian) configure_firewall_debian ;;
  esac
  # bind-address dikelola modul 05 (menghapus dan menulis ulang direktif di semua file .cnf).
  # Jika 03 ikut menulis, kedua modul saling menimpa dan MariaDB di-restart tiap deploy.
  if [ -f "${DEPLOY_ROOT}/scripts/05_network_isolation.sh" ]; then
    info "bind-address dikelola modul 05; dilewati di modul 03."
  else
    configure_db_bind
  fi
  apply_extra_hardening
  ok "Konfigurasi keamanan selesai."
}

main "$@"
