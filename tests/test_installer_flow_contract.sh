#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"

archive_line="$(grep -n 'inspect_archive "${SELECTED_ARCHIVE}"' "$ROOT_DIR/install.sh" | cut -d: -f1)"
upgrade_line="$(grep -n '^    ask_system_upgrade$' "$ROOT_DIR/install.sh" | cut -d: -f1)"
prereq_line="$(grep -n '^    install_prerequisites$' "$ROOT_DIR/install.sh" | cut -d: -f1)"
storage_guard_line="$(grep -n '^        _raid_detect_incomplete_setup$' "$ROOT_DIR/install.sh" | cut -d: -f1)"
inventory_line="$(grep -n '^        show_disk_inventory$' "$ROOT_DIR/install.sh" | cut -d: -f1)"

[[ -n "$archive_line" && -n "$upgrade_line" && -n "$prereq_line" &&
   -n "$storage_guard_line" && -n "$inventory_line" ]]
(( archive_line < upgrade_line && upgrade_line < prereq_line ))
(( storage_guard_line < inventory_line ))

grep -Fq '_raid_detect_incomplete_setup()' "$ROOT_DIR/src/lib/raid.sh"
grep -Fq 'нет проверенного storage.state' "$ROOT_DIR/src/lib/raid.sh"
grep -Fq 'не пытается автоматически продолжить или откатить частичную разметку' "$ROOT_DIR/src/lib/disks.sh"

printf '%s\n' 'Installer flow and interrupted-storage contract: PASS'
