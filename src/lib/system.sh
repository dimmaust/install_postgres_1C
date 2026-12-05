#!/usr/bin/env bash

check_target_system() {
    [[ -r /etc/os-release ]] || die "Не найден /etc/os-release"
    # shellcheck disable=SC1091
    source /etc/os-release

    [[ "${ID:-}" == "ubuntu" ]] || die "Поддерживается только Ubuntu; обнаружено: ${ID:-unknown}"
    [[ "${VERSION_ID:-}" == "${TARGET_UBUNTU_RELEASE}" ]] || \
        die "Требуется Ubuntu ${TARGET_UBUNTU_RELEASE}; обнаружено: ${VERSION_ID:-unknown}"

    local arch
    arch="$(dpkg --print-architecture)"
    [[ "${arch}" == "${TARGET_ARCH}" ]] || die "Требуется архитектура ${TARGET_ARCH}; обнаружено: ${arch}"

    require_command apt-get
    require_command dpkg-deb
    require_command lsblk
    require_command findmnt
    require_command python3
    require_command sha256sum
    log_ok "ОС и архитектура соответствуют целевой конфигурации."
}

ask_system_upgrade() {
    log_info "Перед установкой рекомендуется обновить индексы APT и установленные пакеты."
    if ask_yes_no_default_yes "Выполнить apt-get update и apt-get upgrade?"; then
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
        log_ok "Обновление пакетов завершено."
        if [[ -e /var/run/reboot-required ]]; then
            die "Обновление требует перезагрузки. Автоматическая перезагрузка запрещена. Выполните reboot вручную и повторно запустите установщик."
        fi
    else
        log_warn "Обновление системы пропущено по выбору администратора."
    fi
}

install_prerequisites() {
    local packages=(mdadm parted gdisk util-linux iproute2 rsync smartmontools e2fsprogs bzip2 whiptail python3 ca-certificates ssl-cert)
    log_info "Будут установлены инструменты диагностики дисков и RAID: ${packages[*]}"
    if ask_yes_no_default_yes "Установить перечисленные пакеты?"; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"
        log_ok "Инструменты установлены."
    else
        die "Без обязательных инструментов продолжение невозможно."
    fi
}
