#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/bin"

cat > "$TMP_DIR/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$TMP_DIR/bin/lsblk" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$TMP_DIR/bin/wipefs" <<'EOF'
#!/usr/bin/env bash
printf 'DEVICE OFFSET TYPE UUID LABEL\n'
EOF
cat > "$TMP_DIR/bin/mdadm" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat > "$TMP_DIR/bin/blkid" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
chmod +x "$TMP_DIR/bin/"*
PATH="$TMP_DIR/bin:$PATH"
source "$ROOT_DIR/src/lib/disks.sh"

reason="$(_disk_exclusion_reason /dev/testdisk testdisk sata 0 0)"
[[ -z "$reason" ]] || { printf 'FAIL: clean disk excluded: %s\n' "$reason" >&2; exit 1; }

reason="$(_disk_exclusion_reason /dev/testdisk testdisk sata 0 1)"
[[ "$reason" == 'устройство доступно только для чтения' ]]

reason="$(_disk_exclusion_reason /dev/testdisk testdisk sata 1 0)"
[[ "$reason" == 'съёмное устройство' ]]

reason="$(_disk_exclusion_reason /dev/testdisk testdisk usb 0 0)"
[[ "$reason" == 'USB-устройство' ]]

printf '%s\n' 'Disk classifier contract: PASS'
