#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "${ROOT_DIR}/config/target.conf"

[[ "${TARGET_UBUNTU_RELEASE}" == "24.04" ]]
[[ "${TARGET_ARCH}" == "amd64" ]]
[[ "${TARGET_POSTGRESQL_PACKAGE}" == "postgresql-18" ]]
[[ "${TARGET_POSTGRESQL_VERSION}" == "18.6-13.1C" ]]
[[ "${TARGET_1C_PLATFORM}" == "8.3.27.2490" ]]

grep -q 'RAID10' "${ROOT_DIR}/docs/INSTALLER_SPEC.md"
grep -q 'pg_wal' "${ROOT_DIR}/docs/INSTALLER_SPEC.md"
grep -q 'create_main_cluster = false' "${ROOT_DIR}/docs/INSTALLER_SPEC.md"

echo "Static archive/configuration contract: PASS"
