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

setup_logging() {
    local log_dir=/var/log/postgresql-1c-installer
    mkdir -p "$log_dir"
    LOG_FILE="${log_dir}/installer-$(date +%Y%m%d-%H%M%S)-$$.log"
    touch "$LOG_FILE"
    chmod 0600 "$LOG_FILE"
    exec > >(tee -a "$LOG_FILE") 2>&1
    log_info "Журнал установки: $LOG_FILE"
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
    log_warn "Установщик может разметить выбранные диски и создать RAID. Перед этим будут показаны устройства, серийные номера и схема размещения."
    log_warn "Деструктивный этап запускается только после отдельного ввода точной фразы подтверждения."
}

require_root() {
    if (( EUID != 0 )); then
        log_warn "Для установки требуются права root. Повторный запуск через sudo."
        command -v sudo >/dev/null 2>&1 || die "sudo не найден. Запустите скрипт от root вручную."
        exec sudo bash "${ROOT_DIR}/install.sh" "$@"
    fi
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Не найдена обязательная команда: $1"
}

validate_managed_block() {
    local file="$1" marker="$2" begin_count=0 end_count=0 begin_line=0 end_line=0
    [[ -f "$file" ]] || return 0
    begin_count="$(grep -Fc "# BEGIN ${marker}" "$file" || true)"
    end_count="$(grep -Fc "# END ${marker}" "$file" || true)"
    if (( begin_count != end_count || begin_count > 1 )); then
        die "Повреждены маркеры управляемого блока '${marker}' в ${file}. Автоматическая правка остановлена."
    fi
    if (( begin_count == 1 )); then
        begin_line="$(grep -nF "# BEGIN ${marker}" "$file" | cut -d: -f1)"
        end_line="$(grep -nF "# END ${marker}" "$file" | cut -d: -f1)"
        (( begin_line < end_line )) || die "Неверный порядок маркеров '${marker}' в ${file}."
    fi
}
