#!/usr/bin/env bash

SELECTED_ARCHIVE=""
ARCHIVE_WORK_DIR=""

cleanup_archive() {
    if [[ -n "${ARCHIVE_WORK_DIR:-}" && -d "${ARCHIVE_WORK_DIR}" ]]; then
        rm -rf -- "${ARCHIVE_WORK_DIR}"
    fi
}
trap cleanup_archive EXIT

select_archive() {
    local -a candidates=()
    local file index choice

    while IFS= read -r -d '' file; do candidates+=("${file}"); done < <(
        find "${ROOT_DIR}" -maxdepth 1 -type f -name '*.tar.bz2' -print0
        if [[ -d "${ROOT_DIR}/packages" ]]; then
            find "${ROOT_DIR}/packages" -maxdepth 1 -type f -name '*.tar.bz2' -print0
        fi
    )

    ((${#candidates[@]} > 0)) || die "В корне проекта или packages/ не найдены архивы PostgreSQL."

    printf '\nНайдены установочные архивы:\n'
    for index in "${!candidates[@]}"; do
        printf '  %d) %s (%s)\n' "$((index + 1))" "${candidates[index]}" "$(du -h "${candidates[index]}" | awk '{print $1}')"
    done

    if ((${#candidates[@]} == 1)); then
        SELECTED_ARCHIVE="${candidates[0]}"
        log_info "Найден один архив. Для установки выбран он: ${SELECTED_ARCHIVE}"
    else
        read -r -p "Введите номер архива: " choice
        [[ "${choice}" =~ ^[0-9]+$ ]] || die "Некорректный номер архива."
        (( choice >= 1 && choice <= ${#candidates[@]} )) || die "Номер архива вне диапазона."
        SELECTED_ARCHIVE="${candidates[choice-1]}"
    fi
}

inspect_archive() {
    local archive="$1"
    local package_count=0 server_found=0 client_found=0
    local package package_name package_version package_arch member

    require_command bzip2
    require_command tar
    [[ "${archive}" == *.tar.bz2 ]] || die "На текущем этапе поддерживается только .tar.bz2"
    log_info "Проверка целостности архива..."
    bzip2 -t -- "${archive}" || die "Архив повреждён или имеет неверный формат."

    while IFS= read -r member; do
        [[ -n "${member}" ]] || continue
        [[ "${member}" != /* && "/${member}/" != *"/../"* ]] || \
            die "В архиве обнаружен небезопасный путь: ${member}"
        [[ "${member}" != */* && "${member}" == *.deb ]] || \
            die "Неожиданный элемент в архиве: ${member}. Ожидаются только .deb в корне архива."
    done < <(tar -tjf "${archive}")

    ARCHIVE_WORK_DIR="$(mktemp -d /tmp/postgresql-1c-inspect.XXXXXX)"
    tar -xjf "${archive}" -C "${ARCHIVE_WORK_DIR}" --no-same-owner --no-same-permissions

    printf '\nПакеты внутри архива:\n'
    shopt -s nullglob
    local -a debs=("${ARCHIVE_WORK_DIR}"/*.deb)
    shopt -u nullglob
    ((${#debs[@]} > 0)) || die "В архиве не найдены Debian-пакеты."

    for package in "${debs[@]}"; do
        package_name="$(dpkg-deb -f "${package}" Package)"
        package_version="$(dpkg-deb -f "${package}" Version)"
        package_arch="$(dpkg-deb -f "${package}" Architecture)"
        printf '  %-28s %-22s %s\n' "${package_name}" "${package_version}" "${package_arch}"
        ((package_count += 1))

        if [[ "${package_name}" == "${TARGET_POSTGRESQL_PACKAGE}" ]]; then
            [[ "${package_version}" == "${TARGET_POSTGRESQL_VERSION}" ]] || \
                die "Версия ${package_name} не совпадает с ожидаемой: ${package_version}"
            [[ "${package_arch}" == "${TARGET_ARCH}" ]] || die "Неверная архитектура серверного пакета: ${package_arch}"
            server_found=1
        fi
        if [[ "${package_name}" == "postgresql-client-18" ]]; then
            [[ "${package_version}" == "${TARGET_POSTGRESQL_VERSION}" ]] || \
                die "Версия клиентского пакета не совпадает: ${package_version}"
            [[ "${package_arch}" == "${TARGET_ARCH}" ]] || die "Неверная архитектура клиентского пакета: ${package_arch}"
            client_found=1
        fi
    done

    (( server_found == 1 )) || die "Не найден пакет ${TARGET_POSTGRESQL_PACKAGE} ${TARGET_POSTGRESQL_VERSION}."
    (( client_found == 1 )) || die "Не найден пакет postgresql-client-18 нужной версии."
    log_ok "Проверено пакетов: ${package_count}. Серверная и клиентская версии соответствуют целевой конфигурации."
}
