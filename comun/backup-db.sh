#!/usr/bin/env bash
# Daily PostgreSQL backup to S3 (SSE-S3). Runs on the DB node (the only node with PostgreSQL). Install at /opt/stuvvion/scripts/backup-db.sh
# Reads from /opt/stuvvion/.env: BACKUP_BUCKET (bucket name, no s3://), NODE_NAME (db), BACKUP_DATABASES (space separated, all three).
# Cron (02:00 UTC): see /etc/cron.d/stuvvion-backup created by comun/install-backup-cron.sh
set -euo pipefail
APP_DIR="${STUVVION_DIR:-/opt/stuvvion}"; BACKUP_DIR="$APP_DIR/backups"; RETENTION_LOCAL_DAYS=3
set -a; . "$APP_DIR/.env"; set +a
: "${BACKUP_BUCKET:?}" "${NODE_NAME:?}" "${BACKUP_DATABASES:?}"
CONTAINER="$(cd "$APP_DIR" && docker compose ps -q postgres)"
mkdir -p "$BACKUP_DIR"
exec 9>/var/lock/stuvvion-backup.lock
flock -n 9 || { echo "[$(date -u +%FT%TZ)] backup already running"; exit 1; }
for DB in $BACKUP_DATABASES; do
  TS="$(date -u +%Y%m%d-%H%M)"; FILE="${DB}-${TS}.sql.gz"; LOCAL="$BACKUP_DIR/$FILE"
  echo "[$(date -u +%FT%TZ)] dumping $DB"
  # No -t: cron has no TTY. pg_dump as the superuser inside the container (peer/trust over the local socket).
  docker exec "$CONTAINER" pg_dump -U postgres -d "$DB" --no-owner --format=plain | gzip -9 > "$LOCAL"
  gzip -t "$LOCAL"; [ -s "$LOCAL" ] || { echo "ERROR: empty dump $DB"; rm -f "$LOCAL"; exit 1; }
  aws s3 cp "$LOCAL" "s3://${BACKUP_BUCKET}/db/${NODE_NAME}/${FILE}" --sse AES256 --only-show-errors --region us-east-1
  echo "[$(date -u +%FT%TZ)] OK $FILE -> s3://${BACKUP_BUCKET}/db/${NODE_NAME}/"
done
# STUV Enterprise CX guarda fuera de PostgreSQL los adjuntos y la clave del servidor SFTP. Son del usuario del contenedor: los lee él mismo.
case " $BACKUP_DATABASES " in *" stuvcx "*)
  FILE="cx-files-$(date -u +%Y%m%d-%H%M).tar.gz"; LOCAL="$BACKUP_DIR/$FILE"
  echo "[$(date -u +%FT%TZ)] archiving CX files"
  (cd "$APP_DIR" && docker compose exec -T cx-api tar -c -C /data --warning=no-file-changed . </dev/null) | gzip > "$LOCAL"
  gzip -t "$LOCAL"
  aws s3 cp "$LOCAL" "s3://${BACKUP_BUCKET}/db/${NODE_NAME}/${FILE}" --sse AES256 --only-show-errors --region us-east-1
  echo "[$(date -u +%FT%TZ)] OK $FILE -> s3://${BACKUP_BUCKET}/db/${NODE_NAME}/";;
esac
find "$BACKUP_DIR" -type f \( -name '*.sql.gz' -o -name '*.tar.gz' \) -mtime +"$RETENTION_LOCAL_DAYS" -delete
