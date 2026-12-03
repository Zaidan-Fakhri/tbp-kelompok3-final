#!/usr/bin/env bash
# 04_deploy_services.sh: pasang app, unit systemd, konfigurasi Nginx, halaman 50x.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

APP_DIR="/opt/webapp"
UNIT_DST="/etc/systemd/system/webapp.service"
NGINX_CONF_DST="/etc/nginx/conf.d/webapp.conf"
ERR_PAGE_SRC="${REPO_ROOT}/configs/50x.html"
ERR_PAGE_DST="/usr/share/nginx/html/50x.html"
APP_PORT="${APP_PORT:-8000}"

APP_CHANGED=0
UNIT_CHANGED=0
NGINX_CHANGED=0
NGINX_BACKUP=""

log_info()    { printf '[INFO] %s\n' "$*"; }
log_success() { printf '[SUCCESS] %s\n' "$*"; }
log_warn()    { printf '[WARN] %s\n' "$*" >&2; }
log_error()   { printf '[ERROR] %s\n' "$*" >&2; }

if [[ ${EUID} -ne 0 ]]; then
    log_error "Jalankan sebagai root (sudo)."
    exit 1
fi

# Salin src -> dst hanya jika berbeda. Return 0 = berubah, 1 = sama.
install_if_different() {
    local src="$1" dst="$2" mode="$3" owner="${4:-root:root}"
    if [[ -f "${dst}" ]] && cmp -s "${src}" "${dst}"; then
        return 1
    fi
    install -D -m "${mode}" -o "${owner%%:*}" -g "${owner##*:}" "${src}" "${dst}"
    return 0
}

relabel_selinux() {
    local path="$1"
    if command -v restorecon >/dev/null 2>&1; then
        restorecon -F "${path}" || log_warn "restorecon gagal untuk ${path}"
    fi
}

deploy_app() {
    if install_if_different "${REPO_ROOT}/app/app.py" "${APP_DIR}/app.py" 0644 "root:webapp"; then
        APP_CHANGED=1
        log_success "app.py dipasang/diperbarui."
    else
        log_info "app.py sudah sama, dilewati."
    fi
}

deploy_unit() {
    if install_if_different "${REPO_ROOT}/systemd/webapp.service" "${UNIT_DST}" 0644; then
        UNIT_CHANGED=1
        log_success "Unit webapp.service dipasang/diperbarui."
    else
        log_info "Unit webapp.service sudah sama, dilewati."
    fi
}

# Salin 50x.html hanya jika isinya berbeda (cmp -s).
deploy_error_page() {
    if [[ ! -f "${ERR_PAGE_SRC}" ]]; then
        log_error "File ${ERR_PAGE_SRC} tidak ditemukan."
        return 1
    fi
    install -d -m 0755 "$(dirname "${ERR_PAGE_DST}")"
    if [[ -f "${ERR_PAGE_DST}" ]] && cmp -s "${ERR_PAGE_SRC}" "${ERR_PAGE_DST}"; then
        log_info "50x.html sudah sama, dilewati."
        return 0
    fi
    install -m 0644 -o root -g root "${ERR_PAGE_SRC}" "${ERR_PAGE_DST}"
    relabel_selinux "${ERR_PAGE_DST}"
    NGINX_CHANGED=1
    log_success "50x.html disalin ke ${ERR_PAGE_DST}."
}

# Ubuntu: matikan site bawaan agar tidak bentrok default_server.
disable_default_site() {
    local link="/etc/nginx/sites-enabled/default"
    if [[ -L "${link}" || -e "${link}" ]]; then
        rm -f "${link}"
        NGINX_CHANGED=1
        log_success "Site bawaan Nginx (sites-enabled/default) dinonaktifkan."
    else
        log_info "Site bawaan Nginx tidak aktif, dilewati."
    fi
}

deploy_nginx_conf() {
    local rendered
    rendered="$(mktemp)"
    # Hanya ${APP_PORT} yang disubstitusi; variabel Nginx tidak disentuh.
    # shellcheck disable=SC2016
    APP_PORT="${APP_PORT}" envsubst '${APP_PORT}' \
        < "${REPO_ROOT}/configs/nginx.conf.template" > "${rendered}"

    if [[ -f "${NGINX_CONF_DST}" ]] && cmp -s "${rendered}" "${NGINX_CONF_DST}"; then
        log_info "Konfigurasi Nginx sudah sama, dilewati."
        rm -f "${rendered}"
        return 0
    fi

    if [[ -f "${NGINX_CONF_DST}" ]]; then
        NGINX_BACKUP="$(mktemp)"
        cp -p "${NGINX_CONF_DST}" "${NGINX_BACKUP}"
    fi
    install -D -m 0644 -o root -g root "${rendered}" "${NGINX_CONF_DST}"
    relabel_selinux "${NGINX_CONF_DST}"
    rm -f "${rendered}"
    NGINX_CHANGED=1
    log_success "Konfigurasi Nginx diperbarui."
}

# nginx -t WAJIB lolos sebelum reload; jika gagal, konfigurasi lama dipulihkan.
validate_nginx() {
    if nginx -t >/dev/null 2>&1; then
        log_success "nginx -t lolos."
        if [[ -n "${NGINX_BACKUP}" ]]; then
            rm -f "${NGINX_BACKUP}"
        fi
        return 0
    fi
    log_error "nginx -t GAGAL:"
    nginx -t >&2 || true
    if [[ -n "${NGINX_BACKUP}" ]]; then
        cp -p "${NGINX_BACKUP}" "${NGINX_CONF_DST}"
        rm -f "${NGINX_BACKUP}"
        log_warn "Konfigurasi Nginx lama dipulihkan; Nginx TIDAK di-reload."
    fi
    return 1
}

apply_services() {
    if [[ ${UNIT_CHANGED} -eq 1 ]]; then
        systemctl daemon-reload
    fi
    systemctl enable webapp.service >/dev/null 2>&1 || true
    if systemctl is-active --quiet webapp.service; then
        if [[ ${APP_CHANGED} -eq 1 || ${UNIT_CHANGED} -eq 1 ]]; then
            systemctl restart webapp.service
            log_success "webapp.service di-restart."
        else
            log_info "webapp.service sudah aktif dan tidak berubah."
        fi
    else
        systemctl start webapp.service
        log_success "webapp.service dijalankan."
    fi

    systemctl enable nginx.service >/dev/null 2>&1 || true
    if systemctl is-active --quiet nginx.service; then
        if [[ ${NGINX_CHANGED} -eq 1 ]]; then
            systemctl reload nginx.service
            log_success "Nginx di-reload."
        else
            log_info "Nginx sudah aktif dan tidak berubah."
        fi
    else
        systemctl start nginx.service
        log_success "Nginx dijalankan."
    fi
}

main() {
    deploy_app
    deploy_unit
    deploy_error_page
    disable_default_site
    deploy_nginx_conf
    validate_nginx || exit 1
    apply_services
    log_success "04_deploy_services selesai."
}

main "$@"
