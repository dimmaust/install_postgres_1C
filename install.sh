#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "${ROOT_DIR}/config/target.conf"
source "${ROOT_DIR}/src/lib/common.sh"
source "${ROOT_DIR}/src/lib/system.sh"
source "${ROOT_DIR}/src/lib/archive.sh"
source "${ROOT_DIR}/src/lib/disks.sh"
source "${ROOT_DIR}/src/lib/raid.sh"
source "${ROOT_DIR}/src/lib/postgresql.sh"

main() {
    require_root "$@"
    print_banner
    setup_logging
    check_target_system
    select_archive
    confirm_platform_compatibility
    inspect_archive "${SELECTED_ARCHIVE}"
    ask_system_upgrade
    install_prerequisites
    if load_storage_state; then
        log_info "Используется ранее созданная и проверенная RAID-конфигурация."
    else
        _raid_detect_incomplete_setup
        show_disk_inventory
        if ask_yes_no_default_yes "Создать выбранную RAID-схему на перечисленных дисках? Это уничтожит все данные на них."; then
            create_raid_storage
        else
            die "Без подготовленного RAID продолжение установки PostgreSQL невозможно."
        fi
    fi
    install_postgresql_cluster
    show_next_steps
}

main "$@"
