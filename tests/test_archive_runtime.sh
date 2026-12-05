#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "$ROOT_DIR/config/target.conf"
source "$ROOT_DIR/src/lib/common.sh"
source "$ROOT_DIR/src/lib/archive.sh"

archive="$ROOT_DIR/$TARGET_POSTGRESQL_ARCHIVE"
if [[ ! -f "$archive" ]]; then
    printf '%s\n' 'Archive runtime contract: SKIP (vendor archive not present)'
    exit 0
fi

inspect_archive "$archive"
printf '%s\n' 'Archive runtime contract: PASS'
