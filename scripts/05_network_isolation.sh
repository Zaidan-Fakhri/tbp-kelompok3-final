#!/usr/bin/env bash
# =============================================================================
# scripts/05_network_isolation.sh
# Milestone 3 (UK5) - Network & Database Isolation
#
# Yang dikerjakan (idempotent, aman dijalankan berulang):
#   1. MariaDB : bind-address = 127.0.0.1 dan skip-name-resolve = 1 (tanpa baris ganda)
#   2. firewalld: zona public hanya ssh/http/https; port 3306 & 8000 tidak terdaftar
#   3. SSH     : key-only HANYA jika authorized_keys valid sudah ada (anti-lockout)
#   4. Verifikasi dengan ss -tulpn
#
# Pemakaian : sudo ./scripts/05_network_isolation.sh
# Override  : SSH_KEY_USER=namauser  (user yang authorized_keys-nya dicek)
# =============================================================================
set -euo pipefail

SUDO=""
[[ $EUID -ne 0 ]] && SUDO="sudo"

DB_BIND="127.0.0.1"
ALLOWED_SERVICES=(ssh http https)
BLOCKED_PORTS=(3306/tcp 8000/tcp)
SSHD_MAIN="/etc/ssh/sshd_config"
SSH_MARK_BEGIN="# BEGIN M3-KEY-ONLY (dikelola oleh 05_network_isolation.sh)"
SSH_MARK_END="# END M3-KEY-ONLY"

log()  { echo "[INFO] $*"; }
ok()   { echo "[PASS] $*"; }
warn() { echo "[WARN] $*" >&2; }
fail() { echo "[FAIL] $*" >&2; exit 1; }

# -----------------------------------------------------------------------------
# Util: deteksi layout konfigurasi & nama service MariaDB
# -----------------------------------------------------------------------------
detect_db_paths() {
  if [[ -d /etc/my.cnf.d ]]; then # RHEL / Rocky / Alma
    CNF_DIR="/etc/my.cnf.d"
    CNF_MAIN="/etc/my.cnf.d/server.cnf"
    EXTRA_CNF="/etc/my.cnf"
  elif [[ -d /etc/mysql/mariadb.conf.d ]]; then # Debian / Ubuntu
    CNF_DIR="/etc/mysql/mariadb.conf.d"
    CNF_MAIN="/etc/mysql/mariadb.conf.d/50-server.cnf"
    EXTRA_CNF="/etc/mysql/my.cnf"
  else
    fail "Direktori konfigurasi MariaDB tidak ditemukan. Apakah MariaDB sudah terinstal (modul sebelumnya)?"
  fi

  DB_SVC=""
  for s in mariadb mysql mysqld; do
    if $SUDO systemctl cat "$s" > /dev/null 2>&1; then DB_SVC="$s"; break; fi
  done
  [[ -n "$DB_SVC" ]] || fail "Service MariaDB tidak ditemukan di systemd."
}

db_cnf_fingerprint() {
  local f
  for f in "$CNF_DIR"/*.cnf "$EXTRA_CNF"; do
    [[ -f "$f" ]] && $SUDO cat "$f"
  done | sha256sum
}

wait_for_db_port() {
  local _
  for _ in $(seq 1 20); do
    if $SUDO ss -H -ltn 'sport = :3306' | grep -q .; then return 0; fi
    sleep 1
  done
  return 1
}

# -----------------------------------------------------------------------------
# 1. MariaDB isolation
# -----------------------------------------------------------------------------
configure_mariadb() {
  log "Mengisolasi MariaDB (bind-address=${DB_BIND}, skip-name-resolve=1)..."
  detect_db_paths

  if ! $SUDO test -f "$CNF_MAIN"; then
    printf '[mysqld]\n' | $SUDO tee "$CNF_MAIN" > /dev/null
  fi
  $SUDO test -f "${CNF_MAIN}.bak-m3" || $SUDO cp -a "$CNF_MAIN" "${CNF_MAIN}.bak-m3"

  local before after f
  before=$(db_cnf_fingerprint)

  # Hapus SEMUA direktif lama (aktif) di seluruh file konfigurasi -> cegah baris ganda / konflik
  for f in "$CNF_DIR"/*.cnf "$EXTRA_CNF"; do
    [[ -f "$f" ]] || continue
    $SUDO sed -i -E '/^[[:space:]]*(bind[-_]address|skip[-_]name[-_]resolve)[[:space:]]*(=.*)?$/d' "$f"
  done

  # Tulis ulang tepat satu kali di bawah [mysqld]
  if $SUDO grep -Eq '^\[mysqld\][[:space:]]*$' "$CNF_MAIN"; then
    $SUDO sed -i -E \
      -e "/^\[mysqld\][[:space:]]*\$/a skip-name-resolve = 1" \
      -e "/^\[mysqld\][[:space:]]*\$/a bind-address = ${DB_BIND}" \
      "$CNF_MAIN"
  else
    printf '\n[mysqld]\nbind-address = %s\nskip-name-resolve = 1\n' "$DB_BIND" \
      | $SUDO tee -a "$CNF_MAIN" > /dev/null
  fi

  after=$(db_cnf_fingerprint)

  if [[ "$before" != "$after" ]]; then
    log "Konfigurasi berubah -> restart ${DB_SVC}..."
    $SUDO systemctl enable "$DB_SVC" > /dev/null 2>&1 || true
    $SUDO systemctl restart "$DB_SVC"
  else
    log "Konfigurasi MariaDB sudah sesuai (tidak ada perubahan, tidak restart)."
    $SUDO systemctl is-active --quiet "$DB_SVC" || $SUDO systemctl start "$DB_SVC"
  fi

  wait_for_db_port || fail "MariaDB tidak listen di TCP 3306 setelah restart. Cek: journalctl -u ${DB_SVC}"

  verify_db_listen
  verify_db_unique_directives
}

verify_db_listen() {
  local addrs bad=0 a
  addrs=$($SUDO ss -H -ltn 'sport = :3306' | awk '{print $4}')
  for a in $addrs; do
    case "$a" in
      127.0.0.1:3306 | \[::1\]:3306) ;;
      *) warn "Port 3306 listen pada alamat tidak aman: $a"; bad=1 ;;
    esac
  done
  [[ $bad -eq 0 ]] || fail "MariaDB masih terekspos di luar loopback."
  ok "MariaDB hanya listen di loopback: $(echo "$addrs" | tr '\n' ' ')"
}

verify_db_unique_directives() {
  local n1 n2 f
  n1=0; n2=0
  for f in "$CNF_DIR"/*.cnf "$EXTRA_CNF"; do
    [[ -f "$f" ]] || continue
    n1=$(( n1 + $($SUDO grep -Ecs '^[[:space:]]*bind[-_]address[[:space:]]*=' "$f" || true) ))
    n2=$(( n2 + $($SUDO grep -Ecs '^[[:space:]]*skip[-_]name[-_]resolve' "$f" || true) ))
  done
  if [[ $n1 -eq 1 && $n2 -eq 1 ]]; then
    ok "bind-address & skip-name-resolve masing-masing tepat 1 baris."
  else
    fail "Baris ganda terdeteksi (bind-address=$n1, skip-name-resolve=$n2)."
  fi

  if $SUDO mysqladmin ping --silent > /dev/null 2>&1; then
    ok "MariaDB merespons ping."
  else
    warn "mysqladmin ping gagal (mungkin butuh kredensial). Cek manual."
  fi

  # skip-name-resolve => grant berbasis hostname tidak akan cocok lagi
  local hosts
  hosts=$($SUDO mysql -N -e "SELECT CONCAT(user,'@',host) FROM mysql.user WHERE host NOT IN ('localhost','127.0.0.1','::1','%') AND host NOT REGEXP '^[0-9.:/]+$';" 2>/dev/null || true)
  if [[ -n "$hosts" ]]; then
    warn "Akun dengan host berbasis nama (tidak akan cocok dgn skip-name-resolve):"
    echo "$hosts" | sed 's/^/        /' >&2
  fi
}

# -----------------------------------------------------------------------------
# 2. firewalld
# -----------------------------------------------------------------------------
in_list() { local x="$1"; shift; local i; for i in "$@"; do [[ "$i" == "$x" ]] && return 0; done; return 1; }

configure_firewall() {
  log "Mengonfigurasi firewalld (zona public: ${ALLOWED_SERVICES[*]})..."
  command -v firewall-cmd > /dev/null 2>&1 || fail "firewalld belum terinstal."
  $SUDO systemctl enable --now firewalld > /dev/null 2>&1 || fail "Gagal menjalankan firewalld."

  local fw="$SUDO firewall-cmd --permanent"
  local svc port z

  [[ "$($SUDO firewall-cmd --get-default-zone)" == "public" ]] || $SUDO firewall-cmd --set-default-zone=public > /dev/null

  # Pastikan layanan yang diizinkan terdaftar
  for svc in "${ALLOWED_SERVICES[@]}"; do
    if ! $fw --zone=public --query-service="$svc" > /dev/null 2>&1; then
      $fw --zone=public --add-service="$svc" > /dev/null
      log "  + service $svc ditambahkan ke zona public"
    fi
  done

  # Buang service lain di public (default whitelist)
  for svc in $($fw --zone=public --list-services); do
    if ! in_list "$svc" "${ALLOWED_SERVICES[@]}"; then
      $fw --zone=public --remove-service="$svc" > /dev/null
      log "  - service $svc dihapus dari zona public"
    fi
  done

  # Buang SEMUA port eksplisit di public (termasuk 3306 dan 8000)
  for port in $($fw --zone=public --list-ports); do
    $fw --zone=public --remove-port="$port" > /dev/null
    log "  - port $port dihapus dari zona public"
  done

  # Pastikan 3306/8000 tidak terdaftar di zona mana pun
  for z in $($fw --get-zones); do
    for port in "${BLOCKED_PORTS[@]}"; do
      if $fw --zone="$z" --query-port="$port" > /dev/null 2>&1; then
        $fw --zone="$z" --remove-port="$port" > /dev/null
        log "  - port $port dihapus dari zona $z"
      fi
    done
    for svc in mysql mariadb; do
      if $fw --zone="$z" --query-service="$svc" > /dev/null 2>&1; then
        $fw --zone="$z" --remove-service="$svc" > /dev/null
        log "  - service $svc dihapus dari zona $z"
      fi
    done
  done

  # Zona trusted untuk loopback (sesuai tabel modul)
  if ! $fw --zone=trusted --query-source=127.0.0.0/8 > /dev/null 2>&1; then
    $fw --zone=trusted --add-source=127.0.0.0/8 > /dev/null 2>&1 \
      || warn "Gagal menambah 127.0.0.0/8 ke zona trusted (diabaikan, loopback tetap diizinkan firewalld)."
  fi

  if [[ -n "$($fw --zone=public --list-rich-rules)" ]]; then
    warn "Ada rich rule di zona public. Tinjau manual: firewall-cmd --zone=public --list-rich-rules"
  fi

  $SUDO firewall-cmd --reload > /dev/null # sinkronkan runtime dengan permanent

  # Verifikasi
  local ports_now svcs_now
  ports_now=$($SUDO firewall-cmd --zone=public --list-ports)
  svcs_now=$($SUDO firewall-cmd --zone=public --list-services)
  for svc in "${ALLOWED_SERVICES[@]}"; do
    in_list "$svc" $svcs_now || fail "Service $svc hilang dari zona public (risiko lockout)."
  done
  for port in "${BLOCKED_PORTS[@]}"; do
    if in_list "$port" $ports_now; then fail "Port $port masih terdaftar di zona public."; fi
  done
  ok "Zona public: services=[${svcs_now}] ports=[${ports_now:-kosong}]"

  if ! $SUDO firewall-cmd --get-active-zones | awk '!/^[[:space:]]/{print $1}' | grep -qx public; then
    warn "Zona 'public' tidak aktif pada interface mana pun. Cek: firewall-cmd --get-active-zones"
  fi
}

# -----------------------------------------------------------------------------
# 3. SSH key-only (kondisional - anti lockout)
# -----------------------------------------------------------------------------
configure_ssh() {
  log "Memeriksa prasyarat SSH key-only..."
  local user home ak
  user="${SSH_KEY_USER:-${SUDO_USER:-$(id -un)}}"
  home=$(getent passwd "$user" | cut -d: -f6 || true)
  [[ -n "$home" ]] || { warn "User '$user' tidak ditemukan. SSH key-only DILEWATI."; return 0; }
  ak="$home/.ssh/authorized_keys"

  if ! $SUDO test -s "$ak" || [[ -z "$($SUDO ssh-keygen -l -f "$ak" 2>/dev/null)" ]]; then
    warn "authorized_keys valid untuk '$user' belum ada ($ak)."
    warn "SSH key-only DILEWATI agar tidak terkunci. Pasang kunci dulu (ssh-copy-id), lalu jalankan ulang modul ini."
    return 0
  fi
  log "Kunci SSH valid ditemukan untuk '$user' -> menerapkan key-only."

  local block="${SSH_MARK_BEGIN}
PasswordAuthentication no
PubkeyAuthentication yes"
  if $SUDO sshd -T 2> /dev/null | grep -q '^kbdinteractiveauthentication'; then
    block="${block}
KbdInteractiveAuthentication no"
  fi
  block="${block}
${SSH_MARK_END}"

  local tmp; tmp=$(mktemp)
  # Blok ditaruh PALING ATAS: sshd memakai nilai pertama yang dibaca, jadi
  # mengalahkan 'PasswordAuthentication yes' di drop-in / baris lain.
  { printf '%s\n' "$block"
    $SUDO sed "/^# BEGIN M3-KEY-ONLY/,/^# END M3-KEY-ONLY/d" "$SSHD_MAIN"; } > "$tmp"

  if $SUDO cmp -s "$tmp" "$SSHD_MAIN"; then
    log "sshd_config sudah key-only (tidak ada perubahan)."
  else
    $SUDO test -f "${SSHD_MAIN}.bak-m3" || $SUDO cp -a "$SSHD_MAIN" "${SSHD_MAIN}.bak-m3"
    if ! $SUDO sshd -t -f "$tmp"; then
      rm -f "$tmp"
      fail "Validasi sshd gagal; sshd_config TIDAK diubah."
    fi
    $SUDO install -m 0600 -o root -g root "$tmp" "$SSHD_MAIN"
    $SUDO sshd -t || fail "sshd -t gagal setelah perubahan. Pulihkan: ${SSHD_MAIN}.bak-m3"
    $SUDO systemctl reload sshd 2> /dev/null || $SUDO systemctl reload ssh
    log "sshd di-reload."
  fi
  rm -f "$tmp"

  local pw
  pw=$($SUDO sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2}')
  if [[ "$pw" == "no" ]]; then
    ok "SSH key-only aktif (passwordauthentication=no)."
    warn "Sebelum menutup sesi ini, buka terminal BARU dan uji login pakai kunci."
  else
    warn "passwordauthentication efektif masih '$pw'. Periksa: sshd -T | grep -i auth"
  fi
}

# -----------------------------------------------------------------------------
# 4. Laporan akhir
# -----------------------------------------------------------------------------
final_report() {
  echo
  echo "=== VERIFIKASI AKHIR ==="
  echo "# ss -tulpn (22/80/443/3306/8000)"
  $SUDO ss -tulpn | grep -E ':(22|80|443|3306|8000)[[:space:]]' || true

  local a8000
  a8000=$($SUDO ss -H -ltn 'sport = :8000' | awk '{print $4}' || true)
  for a in $a8000; do
    case "$a" in
      127.0.0.1:8000 | \[::1\]:8000) ok "Aplikasi :8000 hanya di loopback." ;;
      *) warn "Aplikasi listen di $a (diblokir firewall, tapi sebaiknya bind ke 127.0.0.1:8000 di webapp.service)." ;;
    esac
  done

  echo
  echo "# firewall-cmd --zone=public --list-all"
  $SUDO firewall-cmd --zone=public --list-all

  if command -v nmap > /dev/null 2>&1; then
    local ip
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)
    if [[ -n "${ip:-}" ]]; then
      echo
      echo "# nmap self-check ${ip} (3306,8000 harus closed/filtered)"
      $SUDO nmap -Pn -p 22,80,443,3306,8000 "$ip" || true
    fi
  fi
  echo
  ok "Modul 05 selesai."
}

main() {
  configure_mariadb
  configure_firewall
  configure_ssh
  final_report
}

main "$@"
