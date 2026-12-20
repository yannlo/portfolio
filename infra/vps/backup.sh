#!/usr/bin/env bash
set -euo pipefail
umask 077

BACKUP_ROOT="${BACKUP_ROOT:-/srv/backups}"
STAMP="${BACKUP_STAMP:-$(date -u +%Y%m%dT%H%M%SZ)}"
DEST="$BACKUP_ROOT/$STAMP"
mkdir -p "$DEST"

docker exec db-postgres-1 pg_dump -U postgres -Fc yannlo > "$DEST/yannlo.dump"

tar -C /srv/mail/data -czf "$DEST/mail-data.tgz" mail state config roundcube

tar -C /srv -czf "$DEST/yannlo-config.tgz" \
  db/tenants.env db/init/20-yannlo.sh \
  yannlo/.env yannlo/docker-compose.yml \
  proxy/sites-enabled/yannlo.caddy \
  mail/docker-compose.yml

find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
  -name '20??????T??????Z' -mtime +14 -exec rm -rf {} +

printf 'yannlo backup written to %s\n' "$DEST"
