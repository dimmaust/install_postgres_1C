#!/usr/bin/env bash

_pg_backup_config() {
    local file="$1" backup_dir
    [[ -e "$file" ]] || return 0
    backup_dir="/var/backups/postgresql-1c-installer/$(date +%Y%m%d-%H%M%S-%N)"
    mkdir -p "$backup_dir"
    cp -a "$file" "$backup_dir/$(basename "$file")"
    log_info "Резервная копия $file: $backup_dir/$(basename "$file")"
}

_pg_cluster_start_mode() {
    local file="$1"
    awk '
        {
            sub(/[[:space:]]*#.*/, "")
            gsub(/^[[:space:]]+|[[:space:]]+$/, "")
            if (length($0)) {
                print
                exit
            }
        }
    ' "$file"
}

_pg_disable_automatic_cluster() {
    local file=/etc/postgresql-common/createcluster.conf
    mkdir -p "$(dirname "$file")"
    command -v pg_conftool >/dev/null 2>&1 || die "Не найдена pg_conftool после установки postgresql-common."
    if [[ -f "$file" ]] && [[ "$(pg_conftool -b -s "$file" show create_main_cluster 2>/dev/null || true)" == off ]]; then
        return 0
    fi
    _pg_backup_config "$file"
    touch "$file"
    pg_conftool "$file" set create_main_cluster false
    [[ "$(pg_conftool -b -s "$file" show create_main_cluster)" == off ]] || \
        die "Не удалось отключить автоматическое создание кластера PostgreSQL."
}

_pg_install_archive_packages() {
    local deb package
    local -a common_debs=() remaining_debs=()
    shopt -s nullglob
    local -a debs=("${ARCHIVE_WORK_DIR}"/*.deb)
    shopt -u nullglob
    ((${#debs[@]} > 0)) || die "Не найдены извлечённые .deb пакеты."

    if dpkg-query -W -f='${Status} ${Version}' postgresql-18 2>/dev/null | \
        grep -Fq "install ok installed ${TARGET_POSTGRESQL_VERSION}"; then
        log_ok "PostgreSQL ${TARGET_POSTGRESQL_VERSION} уже установлен; повторная установка пакетов пропущена."
        _pg_disable_automatic_cluster
        return 0
    fi

    for deb in "${debs[@]}"; do
        package="$(dpkg-deb -f "$deb" Package)"
        case "$package" in
            postgresql-common|postgresql-client-common) common_debs+=("$deb") ;;
            *) remaining_debs+=("$deb") ;;
        esac
    done
    ((${#common_debs[@]} == 2)) || die "В архиве должны присутствовать postgresql-common и postgresql-client-common."

    log_info "План APT для postgresql-common и postgresql-client-common:"
    apt-get --simulate install --no-install-recommends "${common_debs[@]}"
    ask_yes_no_default_yes "Установить общие пакеты и их зависимости?" || die "Установка общих пакетов отменена."
    log_info "Установка postgresql-common до серверного пакета."
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${common_debs[@]}"
    _pg_disable_automatic_cluster

    log_info "План APT для PostgreSQL 1С и библиотек:"
    apt-get --simulate install --no-install-recommends "${remaining_debs[@]}"
    ask_yes_no_default_yes "Установить PostgreSQL 1С и перечисленные зависимости?" || die "Установка PostgreSQL отменена."
    log_info "Установка PostgreSQL 1С и библиотек из проверенного архива."
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${remaining_debs[@]}"
    dpkg-query -W -f='${Status} ${Version}\n' postgresql-18 | grep -Fq "install ok installed ${TARGET_POSTGRESQL_VERSION}" || \
        die "Установленная версия PostgreSQL не соответствует ${TARGET_POSTGRESQL_VERSION}."
}

confirm_platform_compatibility() {
    local phrase expected
    [[ "$TARGET_1C_PLATFORM_COMPATIBILITY_CONFIRMED" == yes ]] && return 0
    log_warn "Официальная публичная матрица подтверждает PostgreSQL ${TARGET_POSTGRESQL_VERSION} для Ubuntu ${TARGET_UBUNTU_RELEASE}, но не связывает его с точной сборкой платформы 1С ${TARGET_1C_PLATFORM}."
    log_warn "Публичное описание ветки 8.3.27 указывает PostgreSQL 16. Совместимость с PostgreSQL 18.6-13.1C для этой сборки не подтверждена."
    expected="EXPERIMENTAL ${TARGET_1C_PLATFORM} + PostgreSQL ${TARGET_POSTGRESQL_VERSION}"
    printf '\nДля тестовой установки с неподтверждённой совместимостью введите точно:\n%s\n' "$expected"
    read -r -p '> ' phrase
    [[ "$phrase" == "$expected" ]] || die "Экспериментальная установка не подтверждена. Диски не изменены."
}

_pg_ensure_cluster_locale() {
    local file=/etc/locale.gen
    if locale -a | tr '[:upper:]' '[:lower:]' | grep -qx 'ru_ru.utf8'; then
        log_ok "Локаль ${TARGET_LOCALE} уже сгенерирована."
        return 0
    fi
    command -v locale-gen >/dev/null 2>&1 || die "Локаль ${TARGET_LOCALE} отсутствует, а locale-gen не установлен."
    [[ -f "$file" ]] || die "Не найден $file для генерации локали."
    _pg_backup_config "$file"
    if grep -Eq '^[[:space:]]*#[[:space:]]*ru_RU\.UTF-8[[:space:]]+UTF-8' "$file"; then
        sed -i -E 's/^[[:space:]]*#[[:space:]]*(ru_RU\.UTF-8[[:space:]]+UTF-8)/\1/' "$file"
    elif ! grep -Eq '^[[:space:]]*ru_RU\.UTF-8[[:space:]]+UTF-8' "$file"; then
        printf '%s UTF-8\n' "$TARGET_LOCALE" >> "$file"
    fi
    locale-gen "$TARGET_LOCALE"
    locale -a | tr '[:upper:]' '[:lower:]' | grep -qx 'ru_ru.utf8' || die "Не удалось сгенерировать локаль ${TARGET_LOCALE}."
}

_pg_add_systemd_mount_dependencies() {
    local unit_dir=/etc/systemd/system/postgresql@18-main.service.d
    local dropin="${unit_dir}/storage.conf" tmp
    mkdir -p "$unit_dir"
    validate_managed_block "$dropin" 'PostgreSQL 1C Installer: storage mounts'
    if [[ -f "$dropin" ]] && ! grep -q '# BEGIN PostgreSQL 1C Installer: storage mounts' "$dropin"; then
        die "Обнаружен сторонний systemd drop-in $dropin без маркеров установщика. Автоматическая замена запрещена."
    fi
    _pg_backup_config "$dropin"
    tmp="$(mktemp)"
    if [[ -f "$dropin" ]]; then
        awk '
            /# BEGIN PostgreSQL 1C Installer: storage mounts/ { skip=1; next }
            /# END PostgreSQL 1C Installer: storage mounts/ { skip=0; next }
            !skip { print }
        ' "$dropin" > "$tmp"
    fi
    {
        printf '# BEGIN PostgreSQL 1C Installer: storage mounts\n'
        printf '[Unit]\nRequiresMountsFor=%s\n' "$TARGET_DATA_MOUNT"
        if [[ "$TARGET_LOG_DIR" == "$TARGET_LOG_MOUNT" ]]; then
            printf 'RequiresMountsFor=%s\n' "$TARGET_LOG_MOUNT"
        fi
        printf '# END PostgreSQL 1C Installer: storage mounts\n'
        cat "$tmp"
    } > "$dropin"
    rm -f "$tmp"
    systemctl daemon-reload
}

_pg_configure_text_logs() {
    local config=/etc/postgresql/18/main/postgresql.conf tmp
    local log_dir="$TARGET_LOG_DIR"
    mkdir -p "$log_dir"
    chown postgres:postgres "$log_dir"
    chmod 0750 "$log_dir"
    validate_managed_block "$config" 'PostgreSQL 1C Installer: text log placement'
    _pg_backup_config "$config"
    tmp="$(mktemp)"
    awk '
        /# BEGIN PostgreSQL 1C Installer: text log placement/ { skip=1; next }
        /# END PostgreSQL 1C Installer: text log placement/ { skip=0; next }
        !skip { print }
    ' "$config" > "$tmp"
    cat "$tmp" > "$config"
    rm -f "$tmp"
    cat >> "$config" <<EOF

# BEGIN PostgreSQL 1C Installer: text log placement
logging_collector = on
log_destination = 'stderr'
log_directory = '${log_dir}'
log_filename = 'postgresql-%Y-%m-%d_%H%M%S.log'
# END PostgreSQL 1C Installer: text log placement
EOF
}

_pg_configure_1c_profile() {
    local total_mb reserve_gb usable_mb cpu_count sessions
    local shared_mb temp_mb work_mb maintenance_mb effective_mb max_connections autovacuum_workers
    local config=/etc/postgresql/18/main/postgresql.conf tmp

    validate_managed_block "$config" 'PostgreSQL 1C Installer: 1C profile'
    if grep -q '# BEGIN PostgreSQL 1C Installer: 1C profile' "$config"; then
        local recalculate
        read -r -p 'Стартовый профиль 1С уже существует. Пересчитать и заменить его? [y/N]: ' recalculate
        case "${recalculate,,}" in
            y|yes|д|да) ;;
            *) log_info "Существующий профиль PostgreSQL для 1С сохранён без изменений."; return 0 ;;
        esac
    fi

    total_mb="$(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo)"
    cpu_count="$(lscpu -p=CORE,SOCKET | awk -F, '!/^#/ {print $1 "," $2}' | sort -u | wc -l | tr -d '[:space:]')"
    [[ "$total_mb" =~ ^[0-9]+$ && "$cpu_count" =~ ^[0-9]+$ ]] || die "Не удалось определить RAM или число CPU."

    (( total_mb > 0 && cpu_count > 0 )) || die "Определено некорректное количество RAM или физических CPU-ядер."
    printf '\nАппаратные ресурсы: RAM %s MiB, CPU %s физических ядер.\n' "$total_mb" "$cpu_count"
    printf '\nПодсказка по резерву RAM:\n'
    printf '  - Это память, которую установщик вычитает из RAM перед расчётом стартового профиля PostgreSQL.\n'
    printf '  - Для Ubuntu Server без других прикладных служб можно начать с резерва 2 GiB.\n'
    printf '  - Если на сервере работают другие службы, добавьте их пиковое потребление памяти к резерву ОС.\n'
    printf '  - 0 означает, что вся обнаруженная RAM участвует в расчёте; ОС всё равно будет использовать память.\n'
    printf '  - Если не знаете фактическое потребление, оставьте рекомендуемое значение 2 GiB и проверьте swap/доступную RAM под нагрузкой.\n'
    while true; do
        read -r -p 'Сколько GiB RAM оставить ОС и другим службам? [2]: ' reserve_gb
        reserve_gb="${reserve_gb:-2}"
        [[ "$reserve_gb" =~ ^[0-9]+$ ]] || { log_warn "Введите целое число GiB."; continue; }
        (( reserve_gb * 1024 < total_mb )) || { log_warn "Резерв должен быть меньше общей RAM."; continue; }
        break
    done
    printf '\nПодсказка по числу сеансов 1С:\n'
    printf '  - Укажите максимальное число одновременно открытых сеансов во всех информационных базах этого кластера.\n'
    printf '  - Это не количество заведённых пользователей: учитывайте только тех, кто реально работает одновременно.\n'
    printf '  - Посмотрите список «Сеансы» в консоли администрирования кластера 1С в часы пик; желательно сделать несколько замеров.\n'
    printf '  - Если статистики пока нет, оцените пиковое число одновременно работающих пользователей и ожидаемый рост.\n'
    while true; do
        read -r -p 'Ожидаемое максимальное число одновременных сеансов 1С: ' sessions
        [[ "$sessions" =~ ^[1-9][0-9]*$ ]] && break
        log_warn "Введите положительное целое число."
    done

    usable_mb=$((total_mb - reserve_gb * 1024))
    shared_mb=$((usable_mb / 4))
    effective_mb=$((usable_mb - shared_mb))
    temp_mb=32
    work_mb=$((usable_mb / 64))
    (( work_mb < 32 )) && work_mb=32
    (( work_mb > 256 )) && work_mb=256
    maintenance_mb=$((usable_mb / 32))
    (( maintenance_mb < 256 )) && maintenance_mb=256
    (( maintenance_mb > 4096 )) && maintenance_mb=4096
    max_connections=$(((sessions + 3) / 4))
    (( max_connections < 500 )) && max_connections=500
    autovacuum_workers=$(((cpu_count + 3) / 4))
    (( autovacuum_workers < 4 )) && autovacuum_workers=4

    if (( usable_mb < 8192 )); then
        log_warn "В методике 1С для рассматриваемого профиля указан диапазон RAM от 8 GiB. Доступно ${usable_mb} MiB; параметры будут только стартовыми."
    fi
    if (( cpu_count < 4 || cpu_count > 256 || usable_mb > 524288 )); then
        log_warn "Аппаратная конфигурация выходит за диапазон методики 1С (4–256 CPU-ядер, 8–512 GiB RAM). Проверьте расчёт вручную."
    fi
    if (( max_connections > 8000 )); then
        die "Расчёт max_connections=${max_connections} выходит за верхнюю границу 8000 из методики 1С. Требуется отдельный проект настройки."
    fi

    printf '\nРасчёт стартового профиля 1С (официальная методика 1С, часть 2):\n'
    printf '  shared_buffers                 = %sMB\n' "$shared_mb"
    printf '  effective_cache_size           = %sMB\n' "$effective_mb"
    printf '  temp_buffers                   = %sMB\n' "$temp_mb"
    printf '  work_mem                       = %sMB\n' "$work_mb"
    printf '  maintenance_work_mem           = %sMB\n' "$maintenance_mb"
    printf '  max_connections                = %s (сеансы 1С / 4, диапазон методики 500–8000)\n' "$max_connections"
    printf '  max_locks_per_transaction      = 512\n'
    printf '  autovacuum_max_workers         = %s\n' "$autovacuum_workers"
    printf '  random_page_cost               = 1.5 (RAID)\n'
    printf '  effective_io_concurrency       = 2 (RAID)\n'
    log_info "Методика 1С также рекомендует оценить HyperThreading и энергосбережение BIOS; установщик эти настройки прошивки не меняет."
    log_warn "Параметр standard_conforming_strings=off меняет трактовку обратной косой черты в строковых литералах для всего кластера. Это настройка совместимости 1С; учитывайте её, если на PostgreSQL будут другие приложения."
    if ! ask_yes_no_default_yes "Применить этот стартовый профиль PostgreSQL для 1С?"; then
        log_warn "Профиль производительности не изменён; сохраняются настройки PostgreSQL по умолчанию и настройки расположения логов."
        return 0
    fi

    _pg_backup_config "$config"
    tmp="$(mktemp)"
    awk '
        /# BEGIN PostgreSQL 1C Installer: 1C profile/ { skip=1; next }
        /# END PostgreSQL 1C Installer: 1C profile/ { skip=0; next }
        !skip { print }
    ' "$config" > "$tmp"
    cat "$tmp" > "$config"
    rm -f "$tmp"
    cat >> "$config" <<EOF

# BEGIN PostgreSQL 1C Installer: 1C profile
# Source: https://its.1c.ru/db/content/metod8dev/src/developers/scalability/administration/postgresql/i8105866.htm
shared_buffers = '${shared_mb}MB'
effective_cache_size = '${effective_mb}MB'
temp_buffers = '${temp_mb}MB'
work_mem = '${work_mb}MB'
maintenance_work_mem = '${maintenance_mb}MB'
max_connections = ${max_connections}
max_locks_per_transaction = 512
autovacuum = on
autovacuum_max_workers = ${autovacuum_workers}
autovacuum_naptime = 20s
checkpoint_completion_target = 0.9
bgwriter_delay = 20ms
bgwriter_lru_multiplier = 4.0
bgwriter_lru_maxpages = 400
effective_io_concurrency = 2
random_page_cost = 1.5
from_collapse_limit = 20
join_collapse_limit = 20
geqo = on
geqo_threshold = 12
standard_conforming_strings = off
escape_string_warning = off
jit = off
fsync = on
# END PostgreSQL 1C Installer: 1C profile
EOF
    log_ok "Стартовый профиль PostgreSQL для 1С записан. Параметры требуют проверки под реальной нагрузкой."
}

_pg_set_postgres_password() {
    local password confirmation sql_password
    local password_type
    password_type="$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc "SELECT CASE WHEN rolpassword LIKE 'SCRAM-SHA-256$%' THEN 'scram' ELSE 'other' END FROM pg_authid WHERE rolname = 'postgres'" postgres)"
    if [[ "$password_type" == scram ]]; then
        log_info "У роли postgres уже установлен SCRAM-пароль; повторный ввод не требуется."
        return 0
    fi
    while true; do
        read -r -s -p 'Задайте пароль роли PostgreSQL postgres (SUPERUSER, не менее 8 символов): ' password
        printf '\n'
        read -r -s -p 'Повторите пароль: ' confirmation
        printf '\n'
        [[ "$password" == "$confirmation" ]] || { log_warn "Пароли не совпадают."; continue; }
        ((${#password} >= 8)) || { log_warn "Пароль должен содержать не менее 8 символов."; continue; }
        break
    done
    sql_password="${password//\'/\'\'}"
    printf "SET password_encryption = 'scram-sha-256';\nALTER ROLE postgres PASSWORD '%s';\n" "$sql_password" | \
        runuser -u postgres -- psql -p "$TARGET_PORT" -X -v ON_ERROR_STOP=1 -d postgres >/dev/null
    unset password confirmation sql_password
    log_ok "Для роли postgres установлен пароль с SCRAM-SHA-256. Локальная peer-аутентификация сохранена."
}

_pg_validate_client_network() {
    local input="$1"
    python3 - "$input" <<'PY'
import ipaddress, sys
try:
    value = sys.argv[1]
    network = ipaddress.ip_network(value, strict=False)
    if network.prefixlen == 0 or network.network_address.is_unspecified or network.network_address.is_multicast:
        raise ValueError("не допускается маршрут ко всему интернету, unspecified или multicast")
    print(network.with_prefixlen)
except ValueError as exc:
    print(f"Недопустимый IP/CIDR: {exc}", file=sys.stderr)
    raise SystemExit(1)
PY
}

_pg_configure_ufw_rule() {
    local network="$1" status verbose policy rules line found=0 expected_source
    expected_source="$network"
    [[ "$network" != */32 ]] || expected_source="${network%/32}"
    [[ "$network" != */128 ]] || expected_source="${network%/128}"
    if ! command -v ufw >/dev/null 2>&1; then
        log_warn "UFW не установлен. Внешний firewall должен ограничивать TCP/${TARGET_PORT} сетью ${network}."
        return 0
    fi
    status="$(ufw status 2>/dev/null || true)"
    if ! grep -q '^Status: active' <<< "$status"; then
        log_warn "UFW не активен. Внешний firewall должен ограничивать TCP/${TARGET_PORT} сетью ${network}."
        return 0
    fi

    verbose="$(ufw status verbose 2>/dev/null)"
    policy="$(awk '/^Default:/ {print $2; exit}' <<< "$verbose")"
    [[ "$policy" == deny ]] || die "UFW активен, но входящая политика не deny. Нельзя гарантировать ограничение TCP/${TARGET_PORT}; настройте firewall вручную."

    rules="$(ufw status numbered 2>/dev/null)"
    while IFS= read -r line; do
        [[ "$line" == *"${TARGET_PORT}/tcp"* ]] || continue
        if [[ "$line" == *'ALLOW IN'* && "$line" == *"$expected_source"* ]]; then
            found=1
        else
            die "Обнаружено конфликтующее правило UFW для TCP/${TARGET_PORT}: ${line}. Исправьте его вручную перед продолжением."
        fi
    done <<< "$rules"

    if (( found == 0 )); then
        ufw allow from "$network" to any port "$TARGET_PORT" proto tcp comment 'PostgreSQL pgAdmin'
    fi
    log_ok "UFW разрешает TCP/${TARGET_PORT} только для ${network}; входящая политика deny."
}

_pg_configure_remote_access() {
    local input network config hba tmp
    if ! ask_yes_no_default_yes "Разрешить удалённое подключение pgAdmin к PostgreSQL?"; then
        log_info "Текущая конфигурация удалённого доступа не изменяется."
        return 0
    fi

    while true; do
        read -r -p 'Введите IP компьютера pgAdmin или CIDR подсеть (например 192.168.10.25 или 192.168.10.0/24): ' input
        if network="$(_pg_validate_client_network "$input")"; then break; fi
    done

    config=/etc/postgresql/18/main/postgresql.conf
    hba=/etc/postgresql/18/main/pg_hba.conf
    validate_managed_block "$config" 'PostgreSQL 1C Installer: remote access'
    validate_managed_block "$hba" 'PostgreSQL 1C Installer: remote access'
    local ssl_cert=/etc/ssl/certs/ssl-cert-snakeoil.pem
    local ssl_key=/etc/ssl/private/ssl-cert-snakeoil.key
    [[ -r "$ssl_cert" && -r "$ssl_key" ]] || die "Не найдены системные TLS-сертификат/ключ. Установка ssl-cert или отдельного сертификата обязательна для удалённого доступа."
    if getent group ssl-cert >/dev/null 2>&1 && ! id -nG postgres | tr ' ' '\n' | grep -qx ssl-cert; then
        usermod -aG ssl-cert postgres
    fi
    runuser -u postgres -- test -r "$ssl_key" || die "Пользователь postgres не может прочитать TLS-ключ $ssl_key."
    _pg_backup_config "$config"
    tmp="$(mktemp)"
    awk '
        /# BEGIN PostgreSQL 1C Installer: remote access/ { skip=1; next }
        /# END PostgreSQL 1C Installer: remote access/ { skip=0; next }
        !skip { print }
    ' "$config" > "$tmp"
    cat "$tmp" > "$config"
    rm -f "$tmp"
    cat >> "$config" <<EOF

# BEGIN PostgreSQL 1C Installer: remote access
listen_addresses = '*'
password_encryption = 'scram-sha-256'
ssl = on
ssl_cert_file = '${ssl_cert}'
ssl_key_file = '${ssl_key}'
# END PostgreSQL 1C Installer: remote access
EOF

    _pg_backup_config "$hba"
    tmp="$(mktemp)"
    awk '
        /# BEGIN PostgreSQL 1C Installer: remote access/ { skip=1; next }
        /# END PostgreSQL 1C Installer: remote access/ { skip=0; next }
        !skip { print }
    ' "$hba" > "$tmp"
    {
        printf '# BEGIN PostgreSQL 1C Installer: remote access\n'
        printf 'hostssl all postgres %s scram-sha-256\n' "$network"
        printf '# END PostgreSQL 1C Installer: remote access\n'
        cat "$tmp"
    } > "$hba"
    rm -f "$tmp"

    _pg_configure_ufw_rule "$network"

    systemctl restart postgresql@18-main.service
    systemctl is-active --quiet postgresql@18-main.service || die "PostgreSQL не запустился после включения удалённого доступа."
    [[ "$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc 'SHOW ssl' postgres)" == on ]] || die "TLS/SSL не включён в PostgreSQL."
    runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc "SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL" postgres | \
        grep -qx '0' || die "В pg_hba.conf обнаружены ошибки."
    log_ok "Удалённый доступ настроен: роль postgres, сеть ${network}, SCRAM-SHA-256, TCP/${TARGET_PORT}."
    log_warn "Используется самоподписанный системный TLS-сертификат. SSL mode=require шифрует соединение без проверки подлинности сервера; для verify-ca/verify-full замените сертификат на доверенный УЦ."
    printf 'pgAdmin: Host = IP сервера (%s), Port = %s, Maintenance DB = postgres, Username = postgres, SSL mode = require.\n' \
        "$(hostname -I | xargs)" "$TARGET_PORT"
}

install_postgresql_cluster() {
    local pgdata="${TARGET_DATA_MOUNT}/18/main"
    local log_file="${TARGET_LOG_DIR}/postgresql-18-main.log"
    local cluster_exists=0

    [[ -d "$TARGET_DATA_MOUNT" ]] || die "Не найден RAID mountpoint данных: $TARGET_DATA_MOUNT"
    [[ "$(findmnt -nro TARGET --target "$TARGET_DATA_MOUNT")" == "$TARGET_DATA_MOUNT" ]] || \
        die "$TARGET_DATA_MOUNT не является отдельной точкой монтирования."
    [[ -d "$TARGET_LOG_DIR" ]] || die "Не подготовлен каталог текстовых логов: $TARGET_LOG_DIR"
    if [[ "$TARGET_LOG_DIR" == "$TARGET_LOG_MOUNT" ]]; then
        [[ "$(findmnt -nro TARGET --target "$TARGET_LOG_DIR")" == "$TARGET_LOG_DIR" ]] || \
            die "$TARGET_LOG_DIR не является отдельной точкой монтирования."
    else
        [[ "$(findmnt -nro TARGET --target "$TARGET_LOG_DIR")" == "$TARGET_DATA_MOUNT" ]] || \
            die "Каталог логов не находится на том же RAID, что и данные."
    fi
    [[ -n "${ARCHIVE_WORK_DIR:-}" && -d "$ARCHIVE_WORK_DIR" ]] || die "Не найден временный каталог проверенного архива."
    if command -v pg_lsclusters >/dev/null 2>&1; then
        local cluster_port
        cluster_port="$(pg_lsclusters --no-header | awk '$1 == "18" && $2 == "main" {print $3; exit}')"
        if [[ -n "$cluster_port" ]]; then
            cluster_exists=1
            [[ "$cluster_port" == "$TARGET_PORT" ]] || die "Кластер 18/main уже использует порт $cluster_port, а целевой порт задан $TARGET_PORT."
        elif pg_lsclusters --no-header | awk -v p="$TARGET_PORT" '$3 == p { found=1 } END { exit !found }'; then
            die "Порт $TARGET_PORT уже назначен другому кластеру PostgreSQL, даже если он остановлен."
        fi
        if pg_lsclusters --no-header | awk -v p="$TARGET_PORT" '$3 == p && !($1 == "18" && $2 == "main") { found=1 } END { exit !found }'; then
            die "Порт $TARGET_PORT также назначен другому кластеру PostgreSQL."
        fi
    fi
    if (( cluster_exists == 0 )) && ss -H -ltn "sport = :${TARGET_PORT}" | grep -q .; then
        die "TCP-порт ${TARGET_PORT} уже занят. PostgreSQL не установлен."
    fi

    _pg_install_archive_packages
    _pg_ensure_cluster_locale
    _pg_add_systemd_mount_dependencies

    if (( cluster_exists == 1 )); then
        [[ -d "$pgdata" ]] || die "Кластер 18/main зарегистрирован, но ожидаемый PGDATA отсутствует: $pgdata"
    else
        [[ ! -e "$pgdata" ]] || die "Каталог PGDATA уже существует без зарегистрированного кластера: $pgdata"
        mkdir -p "$(dirname "$pgdata")"
        chown postgres:postgres "$(dirname "$pgdata")"
        log_info "Создание кластера PostgreSQL 18/main непосредственно на RAID."
        LC_ALL="$TARGET_LOCALE" pg_createcluster --datadir="$pgdata" --logfile="$log_file" \
            --port="$TARGET_PORT" --locale="$TARGET_LOCALE" --encoding="$TARGET_ENCODING" \
            --start-conf=auto 18 main \
            -- \
            --auth-local=peer \
            --auth-host=scram-sha-256
        [[ -d "$pgdata" ]] || die "pg_createcluster не создал каталог данных $pgdata"
        chown -R postgres:postgres "$pgdata"
    fi

    _pg_configure_text_logs
    _pg_configure_1c_profile
    [[ "$(_pg_cluster_start_mode /etc/postgresql/18/main/start.conf)" == auto ]] || \
        die "Кластер не настроен на автоматический запуск при загрузке системы."
    systemctl daemon-reload
    systemctl enable postgresql.service
    log_info "Запуск PostgreSQL 18/main после настройки зависимостей монтирования."
    if systemctl is-active --quiet postgresql@18-main.service; then
        systemctl restart postgresql@18-main.service
    else
        pg_ctlcluster 18 main start
    fi
    systemctl is-active --quiet postgresql@18-main.service || die "Служба postgresql@18-main не активна."

    local actual_data
    actual_data="$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc 'SHOW data_directory' postgres)"
    [[ "$actual_data" == "$pgdata" ]] || die "Фактический data_directory отличается: $actual_data"
    local wal_path
    wal_path="$(readlink -f "$pgdata/pg_wal")"
    [[ "$wal_path" == "$pgdata/pg_wal" || "$wal_path" == "$pgdata"/* ]] || \
        die "pg_wal неожиданно вынесен за пределы PGDATA: $wal_path"
    [[ "$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc 'SHOW log_directory' postgres)" == "$TARGET_LOG_DIR" ]] || \
        die "PostgreSQL использует неожиданный каталог текстовых логов."
    [[ "$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc 'SHOW logging_collector' postgres)" == on ]] || \
        die "PostgreSQL logging_collector не включён."
    [[ "$(runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc 'SHOW port' postgres)" == "$TARGET_PORT" ]] || \
        die "PostgreSQL слушает неожиданный порт."
    pg_isready -h /var/run/postgresql -p "$TARGET_PORT" -q || die "Локальная проверка pg_isready не пройдена."
    runuser -u postgres -- psql -p "$TARGET_PORT" -XAtqc "SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL" postgres | \
        grep -qx '0' || die "В pg_hba.conf обнаружены ошибки."
    [[ ! -e /var/lib/postgresql/18/main ]] || die "Обнаружен неожиданный кластер/каталог /var/lib/postgresql/18/main."
    systemctl is-enabled --quiet postgresql.service || die "Служба postgresql.service не включена для запуска при загрузке."
    local data_mount_unit log_mount_unit
    data_mount_unit="$(systemd-escape --path --suffix=mount "$TARGET_DATA_MOUNT")"
    systemctl show postgresql@18-main.service -p Requires --value | tr ' ' '\n' | grep -Fxq "$data_mount_unit" || \
        die "В systemd не найдена зависимость монтирования каталога данных."
    if [[ "$TARGET_LOG_DIR" == "$TARGET_LOG_MOUNT" ]]; then
        log_mount_unit="$(systemd-escape --path --suffix=mount "$TARGET_LOG_MOUNT")"
        systemctl show postgresql@18-main.service -p Requires --value | tr ' ' '\n' | grep -Fxq "$log_mount_unit" || \
            die "В systemd не найдена зависимость монтирования каталога логов."
    fi
    find "$TARGET_LOG_DIR" -maxdepth 1 -type f -name '*.log' -print -quit | grep -q . || \
        die "В каталоге текстовых логов пока не обнаружены .log файлы."
    log_ok "PostgreSQL ${TARGET_POSTGRESQL_VERSION} установлен; кластер работает на RAID."
    log_info "PGDATA: $actual_data"
    log_info "Каталог текстовых логов: $TARGET_LOG_DIR"
    log_info "pg_wal остаётся внутри PGDATA: $pgdata/pg_wal"
    _pg_set_postgres_password
    _pg_configure_remote_access
}
