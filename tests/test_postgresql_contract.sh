#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "$ROOT_DIR/config/target.conf"
source "$ROOT_DIR/src/lib/common.sh"
source "$ROOT_DIR/src/lib/postgresql.sh"

start_conf="$(mktemp)"
trap 'rm -f "$start_conf"' EXIT
cat > "$start_conf" <<'EOF'
# Automatic startup configuration
#   auto: automatically start the cluster
#   manual: manual startup

auto
EOF
[[ "$(_pg_cluster_start_mode "$start_conf")" == auto ]]
printf '%s\n' '# comments only' 'manual' > "$start_conf"
[[ "$(_pg_cluster_start_mode "$start_conf")" == manual ]]

grep -q "hostssl all postgres %s scram-sha-256" "$ROOT_DIR/src/lib/postgresql.sh"
grep -q "ssl = on" "$ROOT_DIR/src/lib/postgresql.sh"
awk '
    /pg_createcluster --datadir=/ { in_call=1 }
    in_call && /^[[:space:]]*--[[:space:]]*\\$/ { separator=NR }
    in_call && /--auth-local=peer/ && separator && NR > separator { local_auth=1 }
    in_call && /--auth-host=scram-sha-256/ && separator && NR > separator { host_auth=1; in_call=0 }
    END { exit !(separator && local_auth && host_auth) }
' "$ROOT_DIR/src/lib/postgresql.sh" || {
    printf '%s\n' 'FAIL: pg_createcluster must pass auth options after the initdb separator' >&2
    exit 1
}

[[ "$(_pg_validate_client_network 192.168.10.25)" == '192.168.10.25/32' ]]
[[ "$(_pg_validate_client_network 192.168.10.0/24)" == '192.168.10.0/24' ]]
[[ "$(_pg_validate_client_network 2001:db8::5)" == '2001:db8::5/128' ]]
if _pg_validate_client_network 0.0.0.0/0 >/dev/null 2>&1; then
    printf '%s\n' 'FAIL: world-wide IPv4 CIDR was accepted' >&2
    exit 1
fi
if _pg_validate_client_network ::/0 >/dev/null 2>&1; then
    printf '%s\n' 'FAIL: world-wide IPv6 CIDR was accepted' >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR" "$start_conf"' EXIT
mkdir -p "$TMP_DIR/bin"
cat > "$TMP_DIR/bin/runuser" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *'-XAtqc'* ]]; then
    printf 'other\n'
else
    cat > "$CAPTURE_SQL"
fi
EOF
cat > "$TMP_DIR/bin/ufw" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    'status') printf 'Status: active\n' ;;
    'status verbose') printf 'Status: active\nLogging: on\nDefault: deny (incoming), allow (outgoing), disabled (routed)\n' ;;
    'status numbered') printf '%s\n' "${UFW_RULES:-Status: active}" ;;
    *) printf '%s\n' "$*" >> "$CAPTURE_UFW" ;;
esac
EOF
chmod +x "$TMP_DIR/bin/runuser" "$TMP_DIR/bin/ufw"
PATH="$TMP_DIR/bin:$PATH"
export CAPTURE_SQL="$TMP_DIR/password.sql"
export CAPTURE_UFW="$TMP_DIR/ufw.calls"
password="abc'DEFg"
printf '%s\n%s\n%s\n%s\n' '1234567' '1234567' "$password" "$password" | _pg_set_postgres_password >/dev/null
grep -Fq "ALTER ROLE postgres PASSWORD 'abc''DEFg';" "$CAPTURE_SQL"
grep -Fq "SET password_encryption = 'scram-sha-256';" "$CAPTURE_SQL"
grep -Fq 'не менее 8 символов' "$ROOT_DIR/src/lib/postgresql.sh"
grep -Fq 'Подсказка по резерву RAM' "$ROOT_DIR/src/lib/postgresql.sh"
grep -Fq 'Подсказка по числу сеансов 1С' "$ROOT_DIR/src/lib/postgresql.sh"
grep -Fq 'reserve_gb="${reserve_gb:-2}"' "$ROOT_DIR/src/lib/postgresql.sh"
grep -Fq 'RAM оставить ОС и другим службам? [2]' "$ROOT_DIR/src/lib/postgresql.sh"

TARGET_PORT=5432
_pg_configure_ufw_rule 192.168.10.25/32
grep -Fq 'allow from 192.168.10.25/32 to any port 5432 proto tcp comment PostgreSQL pgAdmin' "$CAPTURE_UFW"

UFW_RULES='[ 1] 5432/tcp ALLOW IN Anywhere'
export UFW_RULES
if ( _pg_configure_ufw_rule 192.168.10.25/32 >/dev/null 2>&1 ); then
    printf '%s\n' 'FAIL: conflicting world-wide UFW rule was accepted' >&2
    exit 1
fi

printf '%s\n' 'PostgreSQL remote-access contract: PASS'
