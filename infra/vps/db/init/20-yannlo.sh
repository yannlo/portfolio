#!/bin/sh
set -eu

if [ -z "${YANNLO_DB_PASSWORD:-}" ]; then
  echo "20-yannlo.sh: YANNLO_DB_PASSWORD is required" >&2
  exit 1
fi

psql \
  -v ON_ERROR_STOP=1 \
  -v yannlo_password="$YANNLO_DB_PASSWORD" \
  --username "${POSTGRES_USER:-postgres}" \
  --dbname postgres <<'SQL'
CREATE USER yannlo WITH PASSWORD :'yannlo_password';
CREATE DATABASE yannlo OWNER yannlo;
SQL
