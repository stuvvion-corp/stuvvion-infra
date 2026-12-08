#!/usr/bin/env bash
# Restores a backup from S3 into a SCRATCH database to prove it works (never into a live one).
# Usage: restore-db.sh <s3-key>   e.g. db/db/management-20261207-0200.sql.gz
set -euo pipefail
cd /opt/stuvvion; set -a; . ./.env; set +a
KEY="${1:?usage: restore-db.sh db/db/<database>-YYYYmmdd-HHMM.sql.gz}"
aws s3 cp "s3://${BACKUP_BUCKET}/${KEY}" /tmp/restore.sql.gz --region us-east-1
docker compose exec -T postgres psql -U postgres -c "DROP DATABASE IF EXISTS restore_check" -c "CREATE DATABASE restore_check"
gunzip -c /tmp/restore.sql.gz | docker compose exec -T postgres psql -U postgres -d restore_check -v ON_ERROR_STOP=1 >/dev/null
docker compose exec -T postgres psql -U postgres -d restore_check -tc "SELECT count(*) AS tables FROM information_schema.tables WHERE table_schema NOT IN ('pg_catalog','information_schema')"
docker compose exec -T postgres psql -U postgres -c "DROP DATABASE restore_check"
rm -f /tmp/restore.sql.gz
echo "restore OK"
