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
        printf '  %d) %s (%s, modified %s)\n' "$((index + 1))" "${candidates[index]}" \
            "$(du -h "${candidates[index]}" | awk '{print $1}')" \
            "$(stat -c '%y' "${candidates[index]}" | cut -d. -f1)"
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
    local archive="$1" archive_sha256
    local package_count=0 server_found=0 client_found=0
    local package package_name package_version package_arch package_depends control_dir
    local server_deb="" client_common_deb="" maintscripts_file

    require_command bzip2
    require_command sha256sum
    [[ "${archive}" == *.tar.bz2 ]] || die "На текущем этапе поддерживается только .tar.bz2"
    log_info "Проверка целостности архива..."
    bzip2 -t -- "${archive}" || die "Архив повреждён или имеет неверный формат."
    archive_sha256="$(sha256sum -- "$archive" | awk '{print $1}')"
    [[ "$archive_sha256" == "$TARGET_POSTGRESQL_ARCHIVE_SHA256" ]] || \
        die "SHA-256 архива не совпадает с зафиксированным значением: $archive_sha256"
    log_ok "SHA-256 архива подтверждён: $archive_sha256"

    ARCHIVE_WORK_DIR="$(mktemp -d /tmp/postgresql-1c-inspect.XXXXXX)"
    python3 - "$archive" "$ARCHIVE_WORK_DIR" <<'PY'
import pathlib, shutil, sys, tarfile

archive, destination = sys.argv[1:]
seen = set()
with tarfile.open(archive, mode="r:bz2") as bundle:
    members = bundle.getmembers()
    if not members:
        raise SystemExit("Архив пуст")
    for member in members:
        name = member.name
        if (not member.isfile() or not name.endswith(".deb") or "/" in name or
                "\\" in name or name in ("", ".", "..") or name in seen):
            raise SystemExit(f"Небезопасный или неожиданный элемент архива: {name!r}")
        seen.add(name)
        source = bundle.extractfile(member)
        if source is None:
            raise SystemExit(f"Не удалось прочитать элемент архива: {name}")
        target = pathlib.Path(destination) / name
        with source, target.open("xb") as output:
            shutil.copyfileobj(source, output)
PY

    printf '\nПакеты внутри архива:\n'
    shopt -s nullglob
    local -a debs=("${ARCHIVE_WORK_DIR}"/*.deb)
    shopt -u nullglob
    ((${#debs[@]} > 0)) || die "В архиве не найдены Debian-пакеты."

    for package in "${debs[@]}"; do
        package_name="$(dpkg-deb -f "${package}" Package)"
        package_version="$(dpkg-deb -f "${package}" Version)"
        package_arch="$(dpkg-deb -f "${package}" Architecture)"
        package_depends="$(dpkg-deb -f "${package}" Depends 2>/dev/null || true)"
        printf '  %-28s %-22s %s\n' "${package_name}" "${package_version}" "${package_arch}"
        [[ -z "$package_depends" ]] || printf '    Depends: %s\n' "$package_depends"
        ((package_count += 1))

        control_dir="${ARCHIVE_WORK_DIR}/control/${package_name}"
        mkdir -p "$control_dir"
        dpkg-deb -e "$package" "$control_dir"

        if [[ "${package_name}" == "${TARGET_POSTGRESQL_PACKAGE}" ]]; then
            [[ "${package_version}" == "${TARGET_POSTGRESQL_VERSION}" ]] || \
                die "Версия ${package_name} не совпадает с ожидаемой: ${package_version}"
            [[ "${package_arch}" == "${TARGET_ARCH}" ]] || die "Неверная архитектура серверного пакета: ${package_arch}"
            server_found=1
            server_deb="$package"
        fi
        if [[ "${package_name}" == "postgresql-client-18" ]]; then
            [[ "${package_version}" == "${TARGET_POSTGRESQL_VERSION}" ]] || \
                die "Версия клиентского пакета не совпадает: ${package_version}"
            [[ "${package_arch}" == "${TARGET_ARCH}" ]] || die "Неверная архитектура клиентского пакета: ${package_arch}"
            client_found=1
        fi
        if [[ "${package_name}" == "postgresql-client-common" ]]; then
            client_common_deb="$package"
        fi
    done

    (( server_found == 1 )) || die "Не найден пакет ${TARGET_POSTGRESQL_PACKAGE} ${TARGET_POSTGRESQL_VERSION}."
    (( client_found == 1 )) || die "Не найден пакет postgresql-client-18 нужной версии."
    [[ -n "$client_common_deb" ]] || die "Не найден postgresql-client-common с функциями управления кластерами."
    [[ -s "${ARCHIVE_WORK_DIR}/control/${TARGET_POSTGRESQL_PACKAGE}/postinst" ]] || \
        die "В серверном пакете отсутствует postinst; механизм установки изменился."
    grep -q 'configure_version' "${ARCHIVE_WORK_DIR}/control/${TARGET_POSTGRESQL_PACKAGE}/postinst" || \
        die "В postinst серверного пакета не обнаружен вызов configure_version. Требуется повторная проверка процедуры установки."
    dpkg-deb -x "$client_common_deb" "${ARCHIVE_WORK_DIR}/client-common-data"
    maintscripts_file="${ARCHIVE_WORK_DIR}/client-common-data/usr/share/postgresql-common/maintscripts-functions"
    [[ -s "$maintscripts_file" ]] || die "В postgresql-client-common отсутствует maintscripts-functions."
    grep -q 'create_main_cluster()' "$maintscripts_file" || die "Не найдена функция create_main_cluster в maintscripts-functions."
    grep -Fq 'pg_conftool /etc/postgresql-common/createcluster.conf show -bs create_main_cluster' "$maintscripts_file" || \
        die "Не обнаружено чтение create_main_cluster из createcluster.conf."
    grep -Fq '[ "$create" = "off" ] && return 0' "$maintscripts_file" || \
        die "Не обнаружена проверка отключения автоматического создания кластера."
    grep -Fq 'create_main_cluster "$VERSION" "$2"' "$maintscripts_file" || \
        die "configure_version не вызывает create_main_cluster ожидаемым способом."
    log_ok "Проверено пакетов: ${package_count}. Серверная и клиентская версии соответствуют целевой конфигурации."
}
