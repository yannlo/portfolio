#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT="${INFRA_ROOT:-/srv}"

outputs=(
  "$ROOT/yannlo/.env"
  "$ROOT/bootstrap-secrets-yannlo.env"
  "$ROOT/initial-credentials-yannlo.txt"
)
for file in "${outputs[@]}"; do
  if [[ -e "$file" ]]; then
    echo "refusing to overwrite existing file: $file" >&2
    exit 1
  fi
done

if [[ -f "$ROOT/db/tenants.env" ]] && grep -q '^YANNLO_DB_PASSWORD=' "$ROOT/db/tenants.env"; then
  echo "refusing to replace existing YANNLO_DB_PASSWORD in $ROOT/db/tenants.env" >&2
  exit 1
fi

rand_hex() { openssl rand -hex "$1"; }

DB_YANNLO_PASSWORD="$(rand_hex 32)"
APP_SECRET="$(rand_hex 32)"
MAIL_YANNLO_NOREPLY_PASSWORD="$(rand_hex 24)"
MAIL_CONTACT_PASSWORD="$(rand_hex 24)"
MAIL_USER_PASSWORD="$(rand_hex 24)"

mkdir -p "$ROOT/db" "$ROOT/yannlo"
touch "$ROOT/db/tenants.env"
chmod 600 "$ROOT/db/tenants.env"
printf '
YANNLO_DB_PASSWORD=%s
' "$DB_YANNLO_PASSWORD" >> "$ROOT/db/tenants.env"

cat > "$ROOT/yannlo/.env" <<EOF
APP_ENV=prod
APP_DEBUG=0
APP_SECRET=$APP_SECRET
APP_DOMAIN="yannlo.com"
DATABASE_URL="postgresql://yannlo:$DB_YANNLO_PASSWORD@postgres:5432/yannlo?serverVersion=16&charset=utf8"
MAILER_DSN="smtp://noreply@yannlo.com:$MAIL_YANNLO_NOREPLY_PASSWORD@mail.yannlo.com:587"
MESSENGER_TRANSPORT_DSN="doctrine://default?auto_setup=0"
EOF

cat > "$ROOT/bootstrap-secrets-yannlo.env" <<EOF
MAIL_YANNLO_NOREPLY_PASSWORD=$MAIL_YANNLO_NOREPLY_PASSWORD
MAIL_CONTACT_PASSWORD=$MAIL_CONTACT_PASSWORD
MAIL_USER_PASSWORD=$MAIL_USER_PASSWORD
EOF

cat > "$ROOT/initial-credentials-yannlo.txt" <<EOF
Mailbox noreply@yannlo.com: $MAIL_YANNLO_NOREPLY_PASSWORD
Mailbox contact@yannlo.com: $MAIL_CONTACT_PASSWORD
Mailbox yann.loic@yannlo.com: $MAIL_USER_PASSWORD

Copy these values into a password manager, then delete this file and bootstrap-secrets-yannlo.env.
EOF

chmod 600 "${outputs[@]}"
printf 'yannlo secrets rendered under %s\n' "$ROOT"
