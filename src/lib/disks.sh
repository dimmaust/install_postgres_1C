#!/usr/bin/env bash

declare -a DISK_CANDIDATES=()
declare -A DISK_EXCLUSIONS=()
declare -A DISK_DETAILS=()

_disk_kname() { basename -- "$1"; }

_disk_has_holders_or_slaves() {
    local kname="$1" dir
    for dir in "/sys/class/block/${kname}/holders" "/sys/class/block/${kname}/slaves"; do
        [[ ! -d "$dir" ]] && continue
        compgen -G "${dir}/*" >/dev/null && return 0
    done
    return 1
}

_disk_is_in_root_stack() {
    local device="$1" source
    local -a stack=()
    source="$(findmnt -nro SOURCE / 2>/dev/null || true)"
    [[ -n "$source" ]] || return 1
    source="${source%%\[*}"
    [[ "$source" == /dev/* ]] || return 1
    mapfile -t stack < <(lsblk -s -nrpo PATH "$source" 2>/dev/null || true)
    local item
    for item in "${stack[@]}"; do [[ "$item" == "$device" ]] && return 0; done
    return 1
}

_disk_exclusion_reason() {
    local device="$1" kname="$2" tran="$3" removable="$4" readonly="$5"
    local children details signatures device_path swap swap_device
    local -a swap_stack=()

    [[ "$readonly" == 0 ]] || { printf 'устройство доступно только для чтения'; return; }
    [[ "$removable" == 0 ]] || { printf 'съёмное устройство'; return; }
    [[ "${tran,,}" != usb ]] || { printf 'USB-устройство'; return; }
    device_path="$(readlink -f "/sys/class/block/${kname}/device" 2>/dev/null || true)"
    if [[ "$device_path" == *"/usb"* ]]; then
        printf 'USB-устройство'; return
    fi
    _disk_is_in_root_stack "$device" && { printf 'участвует в системном root-стеке'; return; }
    _disk_has_holders_or_slaves "$kname" && { printf 'имеет holders/slaves (RAID, LVM, device-mapper или иное использование)'; return; }

    while IFS= read -r swap; do
        [[ "$swap" == /dev/* ]] || continue
        mapfile -t swap_stack < <(lsblk -s -nrpo PATH "$swap" 2>/dev/null || true)
        for swap_device in "${swap_stack[@]}"; do
            [[ "$swap_device" == "$device" ]] && { printf 'участвует в активном swap'; return; }
        done
    done < <(swapon --show --noheadings --raw --output NAME 2>/dev/null || true)

    children="$(lsblk -nrpo PATH "$device" 2>/dev/null | tail -n +2)"
    [[ -z "$children" ]] || { printf 'содержит дочерние разделы/устройства'; return; }

    details="$(lsblk -nrpo FSTYPE,MOUNTPOINTS "$device" 2>/dev/null | tr -d '[:space:]')"
    [[ -z "$details" ]] || { printf 'обнаружена файловая система или точка монтирования'; return; }

    signatures="$(wipefs -n "$device" 2>/dev/null || true)"
    [[ -z "$(printf '%s' "$signatures" | tail -n +2 | tr -d '[:space:]')" ]] || {
        printf 'обнаружены сигнатуры wipefs'; return;
    }
    if command -v mdadm >/dev/null 2>&1 && mdadm --examine "$device" >/dev/null 2>&1; then
        printf 'обнаружены метаданные mdadm'; return
    fi
    if blkid -p "$device" >/dev/null 2>&1; then
        printf 'blkid обнаружил сигнатуру'; return
    fi
    return 0
}

classify_disks() {
    local row name path type size model serial tran removable readonly kname reason
    DISK_CANDIDATES=()
    DISK_EXCLUSIONS=()
    DISK_DETAILS=()

    log_info "Классификация физических дисков. Существующие данные не изменяются."
    printf '\n%-12s %-12s %-20s %-18s %-8s %s\n' 'Устройство' 'Размер' 'Модель' 'Серийный №' 'Транспорт' 'Результат'
    printf '%s\n' '---------------------------------------------------------------------------------------------------------------'

    while IFS= read -r row; do
        IFS='|' read -r name path type size model serial tran removable readonly <<< "$row"
        [[ "$type" == disk ]] || continue
        kname="${name##*/}"
        reason="$(_disk_exclusion_reason "$path" "$kname" "$tran" "$removable" "$readonly" || true)"
        DISK_DETAILS["$path"]="${size}|${model:-неизвестно}|${serial:-неизвестен}|${tran:-неизвестен}"
        if [[ -z "$reason" ]]; then
            DISK_CANDIDATES+=("$path")
            printf '%-12s %-12s %-20.20s %-18.18s %-8s %s\n' "$path" "$size" "${model:-—}" "${serial:-—}" "${tran:-—}" 'КАНДИДАТ'
        else
            DISK_EXCLUSIONS["$path"]="$reason"
            printf '%-12s %-12s %-20.20s %-18.18s %-8s ИСКЛЮЧЁН: %s\n' "$path" "$size" "${model:-—}" "${serial:-—}" "${tran:-—}" "$reason"
        fi
    done < <(lsblk -J -b -o NAME,PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,RM,RO | python3 -c '
import json, sys
def walk(nodes):
    for n in nodes:
        if n.get("type") == "disk":
            fields = [n.get(k) for k in ("name", "path", "type", "size", "model", "serial", "tran", "rm", "ro")]
            if fields[3] is not None:
                value = int(fields[3])
                fields[3] = f"{value / (1024**3):.1f} GiB" if value >= 1024**3 else f"{value / (1024**2):.0f} MiB"
            fields[7] = "1" if fields[7] else "0"
            fields[8] = "1" if fields[8] else "0"
            print("|".join("" if v is None else str(v).replace("|", " ").replace("\\n", " ") for v in fields))
        walk(n.get("children") or [])
walk(json.load(sys.stdin).get("blockdevices") or [])
')

    printf '\nКандидатов для RAID: %d\n' "${#DISK_CANDIDATES[@]}"
    if ((${#DISK_CANDIDATES[@]} != 2 && ${#DISK_CANDIDATES[@]} != 4)); then
        log_warn "Допустимы строго 2 или 4 безопасных диска. Автоматический выбор не выполняется."
        log_warn "Если предыдущий запуск установщика был прерван во время подготовки дисков, не очищайте сигнатуры вручную до проверки mdadm, lsblk, wipefs и /etc/fstab. Установщик намеренно не пытается автоматически продолжить или откатить частичную разметку."
        return 1
    fi
    return 0
}

select_raid_layout() {
    local choice
    RAID_LAYOUT=""
    if ((${#DISK_CANDIDATES[@]} == 2)); then
        RAID_LAYOUT="raid1"
        log_info "Для двух дисков предусмотрен один RAID1."
    else
        printf '\nВыберите схему для четырёх дисков:\n'
        printf '  1) Один RAID10 (данные, pg_wal и текстовые логи вместе)\n'
        printf '  2) Два независимых RAID1 (данные+pg_wal на первом, текстовые логи на втором)\n'
        read -r -p 'Ваш выбор [1/2]: ' choice
        case "$choice" in
            1) RAID_LAYOUT="raid10" ;;
            2) RAID_LAYOUT="two_raid1" ;;
            *) die "Некорректный выбор RAID-схемы." ;;
        esac
    fi
    log_ok "Выбрана схема: ${RAID_LAYOUT}. На этом этапе диски не изменяются."
}

show_disk_inventory() {
    log_info "Полный список блочных устройств (диагностика):"
    lsblk -e 7 -o NAME,PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,RM,RO,FSTYPE,MOUNTPOINTS
    printf '\n'
    classify_disks || return 1
    select_raid_layout
}

show_next_steps() {
    printf '\n%s\n' 'Итог установщика:'
    printf '  RAID-схема: %s\n' "${RAID_LAYOUT:-не определена}"
    printf '  Каталог данных: %s\n' "$TARGET_DATA_MOUNT"
    printf '  Каталог текстовых логов: %s\n' "${TARGET_LOG_DIR:-не определён}"
    printf '  PostgreSQL: %s\n' "$(pg_lsclusters --no-header 2>/dev/null | awk '$1 == "18" && $2 == "main" {print $4}' || true)"
    printf '%s\n' 'RAID не заменяет резервное копирование.'
}
