#!/usr/bin/env bash

readonly COLOR_RESET=$'\033[0m'
readonly COLOR_RED=$'\033[31m'
readonly COLOR_GREEN=$'\033[32m'
readonly COLOR_YELLOW=$'\033[33m'
readonly COLOR_BLUE=$'\033[34m'

log_info()  { printf '%s[INFO]%s %s\n'  "${COLOR_BLUE}" "${COLOR_RESET}" "$*"; }
log_ok()    { printf '%s[ OK ]%s %s\n'  "${COLOR_GREEN}" "${COLOR_RESET}" "$*"; }
log_warn()  { printf '%s[WARN]%s %s\n'  "${COLOR_YELLOW}" "${COLOR_RESET}" "$*"; }
log_error() { printf '%s[FAIL]%s %s\n' "${COLOR_RED}" "${COLOR_RESET}" "$*" >&2; }

die() {
    log_error "$*"
    exit 1
}

pause_enter() {
    read -r -p "Нажмите Enter для продолжения... " _ || true
}

ask_yes_no_default_yes() {
    local answer
    while true; do
        read -r -p "$1 [Y/n]: " answer || return 1
        case "${answer,,}" in
            ""|y|yes|д|да) return 0 ;;
            n|no|н|нет) return 1 ;;
            *) log_warn "Введите y/yes или n/no. Пустой ответ означает Да." ;;
        esac
    done
}

print_banner() {
    printf '\n%s\n' '============================================================'
    printf '  PostgreSQL 1C Installer\n'
    printf '  Ubuntu Server %s / PostgreSQL %s\n' "${TARGET_UBUNTU_RELEASE}" "${TARGET_POSTGRESQL_VERSION}"
    printf '%s\n\n' '============================================================'
    log_warn "Текущая версия выполняет только предварительные проверки."
    log_warn "Разметка дисков, создание RAID и установка PostgreSQL пока отключены."
}

require_root() {
    if (( EUID != 0 )); then
        die "Запустите скрипт от root: sudo ${ROOT_DIR}/install.sh"
    fi
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Не найдена обязательная команда: $1"
}
