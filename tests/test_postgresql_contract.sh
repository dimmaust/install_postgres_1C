#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "$ROOT_DIR/config/target.conf"
source "$ROOT_DIR/src/lib/common.sh"
source "$ROOT_DIR/src/lib/postgresql.sh"

grep -q "hostssl all postgres %s scram-sha-256" "$ROOT_DIR/src/lib/postgresql.sh"
grep -q "ssl = on" "$ROOT_DIR/src/lib/postgresql.sh"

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
trap 'rm -rf "$TMP_DIR"' EXIT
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
password="abc'DEFghijkLMNOp"
printf '%s\n%s\n' "$password" "$password" | _pg_set_postgres_password >/dev/null
grep -Fq "ALTER ROLE postgres PASSWORD 'abc''DEFghijkLMNOp';" "$CAPTURE_SQL"
grep -Fq "SET password_encryption = 'scram-sha-256';" "$CAPTURE_SQL"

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
