#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
COMPOSE_FILE="$REPO_ROOT/infra/vps/yannlo/docker-compose.yml"
MAIL_COMPOSE_FILE="$REPO_ROOT/infra/vps/mail/docker-compose.yml"
INIT_SCRIPT="$REPO_ROOT/infra/vps/db/init/20-yannlo.sh"
RENDER_SCRIPT="$REPO_ROOT/infra/vps/render-envs.sh"
BACKUP_SCRIPT="$REPO_ROOT/infra/vps/backup.sh"
PROXY_SNIPPET="$REPO_ROOT/infra/vps/proxy/yannlo.caddy"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

for file in "$COMPOSE_FILE" "$MAIL_COMPOSE_FILE" "$INIT_SCRIPT" "$RENDER_SCRIPT" "$BACKUP_SCRIPT" "$PROXY_SNIPPET"; do
  [[ -f "$file" ]] || fail "missing infrastructure file: $file"
done
[[ -x "$INIT_SCRIPT" ]] || fail "database init script is not executable"
[[ -x "$RENDER_SCRIPT" ]] || fail "render script is not executable"
[[ -x "$BACKUP_SCRIPT" ]] || fail "backup script is not executable"
sh -n "$INIT_SCRIPT" || fail "database init script has invalid sh syntax"
bash -n "$RENDER_SCRIPT" || fail "render script has invalid bash syntax"
bash -n "$BACKUP_SCRIPT" || fail "backup script has invalid bash syntax"

export COMPOSE_FILE REPO_ROOT
php <<'PHP'
<?php
require getenv('REPO_ROOT') . '/vendor/autoload.php';

use Symfony\Component\Yaml\Yaml;

$compose = Yaml::parseFile(getenv('COMPOSE_FILE'));
$worker = $compose['services']['worker'] ?? null;
$portfolio = $compose['services']['portfolio'] ?? null;

if (!$portfolio || !$worker) {
    fwrite(STDERR, "portfolio or worker service missing\n");
    exit(1);
}

$expectedCommand = [
    'php',
    'bin/console',
    'messenger:consume',
    'async',
    '--time-limit=3600',
    '--memory-limit=256M',
];
if ($worker['command'] !== $expectedCommand) {
    fwrite(STDERR, "worker command changed unexpectedly\n");
    exit(1);
}
if (($worker['healthcheck']['disable'] ?? null) !== true) {
    fwrite(STDERR, "worker inherited HTTP healthcheck is not disabled\n");
    exit(1);
}
if (($portfolio['healthcheck']['disable'] ?? false) === true) {
    fwrite(STDERR, "portfolio web service must keep its HTTP health behavior\n");
    exit(1);
}
PHP

grep -Fq 'hostname: mail.yannlo.com' "$MAIL_COMPOSE_FILE" \
  || fail "mail compose does not use mail.yannlo.com"
grep -Fq 'roundcube/roundcubemail:1.7.7-apache' "$MAIL_COMPOSE_FILE" \
  || fail "roundcube image is not pinned"

grep -Fq 'mail.yannlo.com {' "$PROXY_SNIPPET" \
  || fail "proxy snippet lacks the mail.yannlo.com block"
grep -Fq 'yannlo.com {' "$PROXY_SNIPPET" \
  || fail "proxy snippet lacks the yannlo.com block"
grep -Fq 'reverse_proxy portfolio:80' "$PROXY_SNIPPET" \
  || fail "proxy snippet does not proxy yannlo.com to portfolio:80"

grep -Fq ":'yannlo_password'" "$INIT_SCRIPT" \
  || fail "database init script does not quote the password as a SQL literal"
if grep -Eq '(^|[^0-9a-fA-F])[0-9a-fA-F]{64}([^0-9a-fA-F]|$)' "$INIT_SCRIPT"; then
  fail "database init script contains a literal hex password"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if env -u YANNLO_DB_PASSWORD sh "$INIT_SCRIPT" >"$tmp/init.out" 2>"$tmp/init.err"; then
  fail "database init script succeeds without YANNLO_DB_PASSWORD"
fi
grep -q 'YANNLO_DB_PASSWORD is required' "$tmp/init.err" \
  || fail "database init script does not clearly report a missing password"

mkdir -p "$tmp/bin"
cat > "$tmp/bin/psql" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$PSQL_ARGS_CAPTURE"
cat > "$PSQL_STDIN_CAPTURE"
EOF
chmod +x "$tmp/bin/psql"

PATH="$tmp/bin:$PATH" \
YANNLO_DB_PASSWORD=test-yannlo-password \
PSQL_ARGS_CAPTURE="$tmp/psql.args" \
PSQL_STDIN_CAPTURE="$tmp/psql.stdin" \
  sh "$INIT_SCRIPT"

grep -Fxq 'yannlo_password=test-yannlo-password' "$tmp/psql.args" \
  || fail "database init script does not pass the password as a psql variable"
if grep -Fq 'test-yannlo-password' "$tmp/psql.stdin"; then
  fail "database init script interpolates the password into SQL text"
fi

mkdir -p "$tmp/root/db"
printf '# tenant database secrets\n' > "$tmp/root/db/tenants.env"
INFRA_ROOT="$tmp/root" bash "$RENDER_SCRIPT" >/dev/null

[[ -f "$tmp/root/yannlo/.env" ]] || fail "yannlo/.env was not rendered"
[[ "$(stat -c '%a' "$tmp/root/yannlo/.env")" = "600" ]] || fail "yannlo/.env is not chmod 600"
grep -q '^YANNLO_DB_PASSWORD=' "$tmp/root/db/tenants.env" \
  || fail "render script does not append YANNLO_DB_PASSWORD to db/tenants.env"
grep -q '^DATABASE_URL="postgresql://yannlo:' "$tmp/root/yannlo/.env" \
  || fail "rendered DATABASE_URL does not use the yannlo database user"
grep -q '^MAILER_DSN="smtp://noreply@yannlo.com:' "$tmp/root/yannlo/.env" \
  || fail "rendered MAILER_DSN does not use the yannlo mailbox"
grep -q '@mail\.yannlo\.com:587"$' "$tmp/root/yannlo/.env" \
  || fail "rendered MAILER_DSN does not use the TLS certificate hostname"

grep -Fq 'pg_dump -U postgres -Fc yannlo' "$BACKUP_SCRIPT" \
  || fail "backup script does not dump the yannlo database"
grep -Fq 'mail-data.tgz' "$BACKUP_SCRIPT" \
  || fail "backup script does not archive mail data"
grep -Fq 'proxy/sites-enabled/yannlo.caddy' "$BACKUP_SCRIPT" \
  || fail "backup script does not archive the proxy snippet"
grep -Fq 'db/tenants.env' "$BACKUP_SCRIPT" \
  || fail "backup script does not archive tenant database secrets"

printf 'yannlo infrastructure tests passed\n'
