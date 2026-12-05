#!/usr/bin/env bash

declare -a RAID_DEVICES=()
declare -a RAID_ARRAYS=()

_raid_backup_config() {
    local file="$1" backup_dir
    [[ -e "$file" ]] || return 0
    backup_dir="/var/backups/postgresql-1c-installer/$(date +%Y%m%d-%H%M%S-%N)"
    mkdir -p "$backup_dir"
    cp -a "$file" "$backup_dir/$(basename "$file")"
    log_info "Резервная копия $file: $backup_dir/$(basename "$file")"
}

_raid_confirmation_phrase() {
    local joined
    joined="$(IFS=,; printf '%s' "${DISK_CANDIDATES[*]}")"
    printf 'CREATE-RAID %s' "$joined"
}

_raid_revalidate_devices() {
    local device kname tran rm ro reason
    local -a current=()
    while IFS='|' read -r device kname tran rm ro; do
        [[ -n "$device" ]] || continue
        reason="$(_disk_exclusion_reason "$device" "$kname" "$tran" "$rm" "$ro" || true)"
        [[ -n "$reason" ]] || current+=("$device")
    done < <(lsblk -J -o PATH,NAME,TYPE,TRAN,RM,RO | python3 -c '
import json, sys
def walk(nodes):
    for n in nodes:
        if n.get("type") == "disk":
            values = [n.get(k) for k in ("path", "name", "tran", "rm", "ro")]
            values[3] = "1" if values[3] else "0"
            values[4] = "1" if values[4] else "0"
            print("|".join(str(v or "") for v in values))
        walk(n.get("children") or [])
walk(json.load(sys.stdin).get("blockdevices") or [])
')

    local expected actual
    expected="$(printf '%s\n' "${DISK_CANDIDATES[@]}" | sort)"
    actual="$(printf '%s\n' "${current[@]}" | sort)"
    [[ "$expected" == "$actual" ]] || die "Список дисков изменился после классификации. Повторите запуск установщика."
}

_raid_partition_disk() {
    local device="$1" label="$2"
    log_info "Создание GPT-раздела на $device" >&2
    sgdisk --zap-all "$device" >&2
    sgdisk --clear --new=1:0:0 --typecode=1:fd00 --change-name="1:${label}" "$device" >&2
    partprobe "$device"
    udevadm settle
    local partition="${device}1"
    [[ "$device" == *[0-9] ]] && partition="${device}p1"
    [[ -b "$partition" ]] || die "После разметки не появился раздел $partition"
    printf '%s' "$partition"
}

_raid_create_array() {
    local array="$1" level="$2" label="$3"
    shift 3
    local -a partitions=("$@")
    [[ ! -e "$array" ]] || die "Устройство $array уже существует. Автоматическое переиспользование запрещено."
    log_info "Создание $array: RAID${level}, диски ${partitions[*]}"
    mdadm --create "$array" --run --verbose --metadata=1.2 \
        --level="$level" --raid-devices="${#partitions[@]}" "${partitions[@]}"
    RAID_ARRAYS+=("$array")
}

_raid_sync_active() {
    local device="${1##*/}"
    awk -v device="$device" '
        $1 == device { in_array=1; next }
        in_array && $0 !~ /^[[:space:]]/ { exit }
        in_array && /(resync|recovery|reshape|check)[[:space:]]*=/ { active=1 }
        END { exit !active }
    ' /proc/mdstat
}

_raid_assert_healthy() {
    local array="$1" expected_count="$2" detail state raid_devices active_devices failed_devices
    local mdstat_status expected_status
    mdadm --detail --test "$array" || die "RAID массив $array не прошёл проверку mdadm."
    detail="$(mdadm --detail "$array")"
    state="$(awk -F: '/State/ {gsub(/[[:space:]]/, "", $2); print $2; exit}' <<< "$detail")"
    raid_devices="$(awk -F: '/Raid Devices/ {gsub(/[[:space:]]/, "", $2); print $2}' <<< "$detail")"
    active_devices="$(awk -F: '/Active Devices/ {gsub(/[[:space:]]/, "", $2); print $2}' <<< "$detail")"
    failed_devices="$(awk -F: '/Failed Devices/ {gsub(/[[:space:]]/, "", $2); print $2}' <<< "$detail")"
    mdstat_status="$(awk -v device="${array##*/}" '
        $1 == device { in_array=1; next }
        in_array && $0 !~ /^[[:space:]]/ { exit }
        in_array && match($0, /\[[U_]+\]/) { print substr($0, RSTART, RLENGTH); exit }
    ' /proc/mdstat)"
    expected_status="[$(printf '%*s' "$expected_count" '' | tr ' ' U)]"
    [[ "$state" == clean && "$raid_devices" == "$expected_count" && \
       "$active_devices" == "$expected_count" && "$failed_devices" == 0 && \
       "$mdstat_status" == "$expected_status" ]] || {
        printf '%s\n' "$detail" >&2
        die "RAID массив $array не находится в полном healthy-состоянии (${expected_status})."
    }
    printf '%s\n' "$detail"
}

_raid_wait_and_format() {
    local array="$1" label="$2" expected_count="$3"
    log_info "Ожидание синхронизации $array..."
    while _raid_sync_active "$array"; do
        sleep 5
    done
    _raid_assert_healthy "$array" "$expected_count"
    mkfs.ext4 -L "$label" "$array"
}

_raid_persist_and_mount() {
    local array="$1" mountpoint="$2" label="$3" uuid line
    uuid="$(blkid -s UUID -o value "$array")"
    [[ -n "$uuid" ]] || die "Не удалось получить UUID файловой системы $array"
    mkdir -p "$mountpoint"
    line="UUID=${uuid} ${mountpoint} ext4 defaults,noatime 0 2"
    _raid_backup_config /etc/fstab
    printf '%s\n' "$line" >> /etc/fstab
    mount "$mountpoint"
    [[ "$(findmnt -nro UUID --target "$mountpoint")" == "$uuid" ]] || die "Проверка монтирования $mountpoint не пройдена."
    log_ok "$array смонтирован в $mountpoint (UUID=$uuid, label=$label)."
}

_raid_write_mdadm_config() {
    local scan entry uuid
    scan="$(mdadm --detail --scan)"
    [[ -n "$scan" ]] || die "mdadm не вернул конфигурацию массивов."
    _raid_backup_config /etc/mdadm/mdadm.conf
    touch /etc/mdadm/mdadm.conf
    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        uuid="$(sed -n 's/.*UUID=\([^ ]*\).*/\1/p' <<< "$entry")"
        [[ -n "$uuid" ]] || die "Не удалось извлечь UUID из строки mdadm: $entry"
        grep -Fq "UUID=${uuid}" /etc/mdadm/mdadm.conf || printf '%s\n' "$entry" >> /etc/mdadm/mdadm.conf
    done <<< "$scan"
    update-initramfs -u -k all
}

_raid_save_state() {
    local state_dir=/var/lib/postgresql-1c-installer state_file tmp
    state_dir=/var/lib/postgresql-1c-installer
    state_file="${state_dir}/storage.state"
    mkdir -p "$state_dir"
    tmp="$(mktemp "${state_dir}/storage.XXXXXX")"
    printf 'layout=%s\ndata_mount=%s\nlog_dir=%s\n' \
        "$RAID_LAYOUT" "$TARGET_DATA_MOUNT" "$TARGET_LOG_DIR" > "$tmp"
    chown root:root "$tmp"
    chmod 0600 "$tmp"
    mv -f "$tmp" "$state_file"
}

load_storage_state() {
    local state_file=/var/lib/postgresql-1c-installer/storage.state key value
    [[ -f "$state_file" && "$(stat -c '%u:%a' "$state_file")" == '0:600' ]] || return 1
    while IFS='=' read -r key value; do
        case "$key" in
            layout) RAID_LAYOUT="$value" ;;
            data_mount) [[ "$value" == "$TARGET_DATA_MOUNT" ]] || return 1 ;;
            log_dir) TARGET_LOG_DIR="$value" ;;
            *) return 1 ;;
        esac
    done < "$state_file"
    case "$RAID_LAYOUT:$TARGET_LOG_DIR" in
        raid1:"${TARGET_DATA_MOUNT}/log"|raid10:"${TARGET_DATA_MOUNT}/log"|two_raid1:"${TARGET_LOG_MOUNT}") ;;
        *) return 1 ;;
    esac
    verify_raid_storage
}

_raid_detect_incomplete_setup() {
    local array mountpoint
    local -a mountpoints=("$TARGET_DATA_MOUNT" "$TARGET_LOG_MOUNT")

    for array in /dev/md0 /dev/md1; do
        if [[ -e "$array" ]]; then
            die "Обнаружен существующий массив $array, но нет проверенного storage.state. Возможна незавершённая предыдущая установка. Автоматическое форматирование/переиспользование запрещено. Проверьте mdadm --detail, /proc/mdstat, lsblk, /etc/fstab и состояние точек монтирования; затем выполните восстановление вручную."
        fi
    done

    for mountpoint in "${mountpoints[@]}"; do
        if findmnt -rn -M "$mountpoint" >/dev/null 2>&1 || \
            awk -v m="$mountpoint" '$2 == m { found=1 } END { exit !found }' /etc/fstab; then
            die "Точка $mountpoint уже смонтирована или прописана в /etc/fstab, но проверенный storage.state отсутствует. Возможна незавершённая предыдущая установка. Автоматическое изменение запрещено; сначала проверьте RAID, UUID, mount и /etc/fstab вручную."
        fi
        if [[ -d "$mountpoint" ]] && find "$mountpoint" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
            die "Каталог $mountpoint не пуст, но проверенный storage.state отсутствует. Возможна незавершённая предыдущая установка или посторонние данные. Автоматическое изменение запрещено; проверьте содержимое вручную."
        fi
    done
}

verify_raid_storage() {
    local detail expected_level expected_count expected_uuid mounted_uuid
    case "$RAID_LAYOUT" in
        raid1) expected_level=raid1; expected_count=2 ;;
        raid10) expected_level=raid10; expected_count=4 ;;
        two_raid1) expected_level=raid1; expected_count=2 ;;
        *) die "Неизвестная сохранённая RAID-схема: $RAID_LAYOUT" ;;
    esac
    [[ -b /dev/md0 ]] || die "Не найден RAID массив /dev/md0 из сохранённого состояния."
    while _raid_sync_active /dev/md0; do sleep 5; done
    _raid_assert_healthy /dev/md0 "$expected_count"
    detail="$(mdadm --detail /dev/md0)"
    grep -Eq "Raid Level[[:space:]]*:[[:space:]]*${expected_level}" <<< "$detail" || die "У /dev/md0 неверный RAID level."
    grep -Eq "Raid Devices[[:space:]]*:[[:space:]]*${expected_count}" <<< "$detail" || die "У /dev/md0 неверное число устройств."
    if [[ "$RAID_LAYOUT" == two_raid1 ]]; then
        [[ -b /dev/md1 ]] || die "Не найден RAID массив /dev/md1."
        while _raid_sync_active /dev/md1; do sleep 5; done
        _raid_assert_healthy /dev/md1 2
        detail="$(mdadm --detail /dev/md1)"
        grep -Eq 'Raid Level[[:space:]]*:[[:space:]]*raid1' <<< "$detail" || die "У /dev/md1 неверный RAID level."
        grep -Eq 'Raid Devices[[:space:]]*:[[:space:]]*2' <<< "$detail" || die "У /dev/md1 неверное число устройств."
        [[ "$(findmnt -nro TARGET --target "$TARGET_LOG_MOUNT")" == "$TARGET_LOG_MOUNT" ]] || die "Не смонтирован RAID логов."
        [[ "$(findmnt -nro FSTYPE --target "$TARGET_LOG_MOUNT")" == ext4 ]] || die "Файловая система RAID логов не ext4."
        expected_uuid="$(blkid -s UUID -o value /dev/md1)"
        mounted_uuid="$(findmnt -nro UUID --target "$TARGET_LOG_MOUNT")"
        [[ -n "$expected_uuid" && "$mounted_uuid" == "$expected_uuid" ]] || die "В точке $TARGET_LOG_MOUNT смонтирован не /dev/md1."
    fi
    [[ "$(findmnt -nro TARGET --target "$TARGET_DATA_MOUNT")" == "$TARGET_DATA_MOUNT" ]] || die "Не смонтирован RAID данных."
    [[ "$(findmnt -nro FSTYPE --target "$TARGET_DATA_MOUNT")" == ext4 ]] || die "Файловая система RAID данных не ext4."
    expected_uuid="$(blkid -s UUID -o value /dev/md0)"
    mounted_uuid="$(findmnt -nro UUID --target "$TARGET_DATA_MOUNT")"
    [[ -n "$expected_uuid" && "$mounted_uuid" == "$expected_uuid" ]] || die "В точке $TARGET_DATA_MOUNT смонтирован не /dev/md0."
    log_ok "Сохранённая RAID-конфигурация проверена."
}

create_raid_storage() {
    local phrase answer partition
    local -a parts=()

    (( ${#DISK_CANDIDATES[@]} == 2 || ${#DISK_CANDIDATES[@]} == 4 )) || die "Недопустимое количество дисков для RAID."
    _raid_revalidate_devices

    [[ ! -e /dev/md0 ]] || die "/dev/md0 уже существует. Выберите отдельную процедуру для существующих массивов."
    if [[ "$RAID_LAYOUT" == two_raid1 ]]; then
        [[ ! -e /dev/md1 ]] || die "/dev/md1 уже существует. Выберите отдельную процедуру для существующих массивов."
    fi
    local mountpoint
    for mountpoint in "$TARGET_DATA_MOUNT"; do
        ! findmnt -rn -M "$mountpoint" >/dev/null 2>&1 || die "$mountpoint уже является точкой монтирования."
        ! awk -v m="$mountpoint" '$2 == m { found=1 } END { exit !found }' /etc/fstab || die "В /etc/fstab уже есть запись для $mountpoint."
        if [[ -d "$mountpoint" ]] && find "$mountpoint" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
            die "$mountpoint существует и не пуст. Автоматическое скрытие данных запрещено."
        fi
    done
    if [[ "$RAID_LAYOUT" == two_raid1 ]]; then
        mountpoint="$TARGET_LOG_MOUNT"
        ! findmnt -rn -M "$mountpoint" >/dev/null 2>&1 || die "$mountpoint уже является точкой монтирования."
        ! awk -v m="$mountpoint" '$2 == m { found=1 } END { exit !found }' /etc/fstab || die "В /etc/fstab уже есть запись для $mountpoint."
        if [[ -d "$mountpoint" ]] && find "$mountpoint" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
            die "$mountpoint существует и не пуст. Автоматическое скрытие данных запрещено."
        fi
    fi

    printf '\nБудут полностью очищены следующие диски:\n'
    local device
    for device in "${DISK_CANDIDATES[@]}"; do
        printf '  %s  %s\n' "$device" "${DISK_DETAILS[$device]}"
    done
    printf '\nСхема: %s\nФайловая система: ext4\n' "$RAID_LAYOUT"
    case "$RAID_LAYOUT" in
        raid1) printf '  /dev/md0 RAID1: %s + %s (данные, pg_wal, текстовые логи)\n' "${DISK_CANDIDATES[0]}" "${DISK_CANDIDATES[1]}" ;;
        raid10) printf '  /dev/md0 RAID10: %s + %s + %s + %s (данные, pg_wal, текстовые логи)\n' "${DISK_CANDIDATES[0]}" "${DISK_CANDIDATES[1]}" "${DISK_CANDIDATES[2]}" "${DISK_CANDIDATES[3]}" ;;
        two_raid1)
            printf '  /dev/md0 RAID1: %s + %s (данные и pg_wal)\n' "${DISK_CANDIDATES[0]}" "${DISK_CANDIDATES[1]}"
            printf '  /dev/md1 RAID1: %s + %s (только текстовые логи PostgreSQL)\n' "${DISK_CANDIDATES[2]}" "${DISK_CANDIDATES[3]}"
            ;;
    esac
    phrase="$(_raid_confirmation_phrase)"
    printf '\nДля подтверждения введите точно:\n%s\n' "$phrase"
    read -r -p '> ' answer
    [[ "$answer" == "$phrase" ]] || die "Подтверждение не совпало. Диски не изменены."

    _raid_revalidate_devices
    for device in "${DISK_CANDIDATES[@]}"; do
        partition="$(_raid_partition_disk "$device" PGDATA)"
        parts+=("$partition")
    done

    case "$RAID_LAYOUT" in
        raid1)
            _raid_create_array /dev/md0 1 pgdata "${parts[@]}"
            _raid_wait_and_format /dev/md0 PGDATA 2
            _raid_persist_and_mount /dev/md0 "$TARGET_DATA_MOUNT" PGDATA
            TARGET_LOG_DIR="${TARGET_DATA_MOUNT}/log"
            ;;
        raid10)
            _raid_create_array /dev/md0 10 pgdata "${parts[@]}"
            _raid_wait_and_format /dev/md0 PGDATA 4
            _raid_persist_and_mount /dev/md0 "$TARGET_DATA_MOUNT" PGDATA
            TARGET_LOG_DIR="${TARGET_DATA_MOUNT}/log"
            ;;
        two_raid1)
            _raid_create_array /dev/md0 1 pgdata "${parts[0]}" "${parts[1]}"
            _raid_create_array /dev/md1 1 pglog "${parts[2]}" "${parts[3]}"
            _raid_wait_and_format /dev/md0 PGDATA 2
            _raid_wait_and_format /dev/md1 PGLOG 2
            _raid_persist_and_mount /dev/md0 "$TARGET_DATA_MOUNT" PGDATA
            _raid_persist_and_mount /dev/md1 "$TARGET_LOG_MOUNT" PGLOG
            TARGET_LOG_DIR="$TARGET_LOG_MOUNT"
            ;;
        *) die "Неизвестная RAID-схема: ${RAID_LAYOUT}" ;;
    esac

    mkdir -p "$TARGET_LOG_DIR"
    _raid_write_mdadm_config
    _raid_save_state
    log_ok "RAID создан, синхронизирован, отформатирован и смонтирован."
    log_warn "RAID не заменяет резервное копирование."
}
