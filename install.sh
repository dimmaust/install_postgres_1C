#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "${ROOT_DIR}/config/target.conf"
source "${ROOT_DIR}/src/lib/common.sh"
source "${ROOT_DIR}/src/lib/system.sh"
source "${ROOT_DIR}/src/lib/archive.sh"
source "${ROOT_DIR}/src/lib/disks.sh"

main() {
    print_banner
    require_root
    check_target_system
    select_archive
    ask_system_upgrade
    install_prerequisites
    inspect_archive "${SELECTED_ARCHIVE}"
    show_disk_inventory
    show_next_steps
}

main "$@"
