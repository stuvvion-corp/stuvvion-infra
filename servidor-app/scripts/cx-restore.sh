#!/usr/bin/env bash
# Restaura un respaldo de STUV Enterprise CX. Nunca escribe sobre la base en uso: restaura en `stuvcx_restore`, la comprueba y, solo con --activar, la intercambia.
#
#   cx-restore.sh <respaldo>              ensayo: restaura, comprueba y borra la copia. No toca el servicio.
#   cx-restore.sh <respaldo> --activar    restaura, comprueba y pone la copia en uso. La base anterior se conserva con otro nombre.
#   cx-restore.sh --archivos <respaldo>   repone los adjuntos y la clave SFTP que falten. No reemplaza los que existen.
#
# <respaldo>: clave de S3 (db/db/stuvcx-20270110-0200.sql.gz, db/db/cx-files-20270110-0200.tar.gz) o ruta de un archivo local.
# En un servidor nuevo, antes: cx-db.sh.
set -euo pipefail
cd "${STUVVION_DIR:-/opt/stuvvion}"
set -a; . ./.env; set +a

FILES=0; ACTIVATE=0; SOURCE=""
for a in "$@"; do
  case "$a" in
    --archivos) FILES=1;;
    --activar) ACTIVATE=1;;
    -*) echo "opción desconocida: $a" >&2; exit 2;;
    *) SOURCE="$a";;
  esac
done
[ -n "$SOURCE" ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

umask 077
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
if [ -f "$SOURCE" ]; then COPY="$SOURCE"; else
  COPY="$TMP/respaldo.gz"
  aws s3 cp "s3://${BACKUP_BUCKET:?}/${SOURCE}" "$COPY" --only-show-errors --region us-east-1
fi
gzip -t "$COPY"

if [ "$FILES" = 1 ]; then
  gunzip -c "$COPY" | docker compose run --rm --no-deps -T --entrypoint tar cx-api -x --skip-old-files -C /data -f -
  echo "archivos repuestos en data/cx"
  exit 0
fi

sql() { docker compose exec -T postgres psql -qXAt -U postgres -v ON_ERROR_STOP=1 "$@"; }
die() { echo "ERROR: $1. La base en uso no se ha tocado." >&2; exit 1; }

echo "== 1. Restaurar en stuvcx_restore =="
sql -c "DROP DATABASE IF EXISTS stuvcx_restore WITH (FORCE)" -c "CREATE DATABASE stuvcx_restore OWNER stuvcx_migrator" \
    -c "REVOKE ALL ON DATABASE stuvcx_restore FROM PUBLIC" -c "GRANT CONNECT ON DATABASE stuvcx_restore TO stuvcx_app"
# El respaldo no dice de quién son las tablas. Si quedaran a nombre de postgres, la aplicación no podría actualizarse y el aislamiento cambiaría de dueño.
{ echo "SET ROLE stuvcx_migrator;"; gunzip -c "$COPY"; } | sql -d stuvcx_restore >/dev/null || die "el respaldo no se pudo restaurar"

echo "== 2. Comprobar =="
check() { local got; got="$(sql -d stuvcx_restore -c "$3")"; [ "$got" = "$2" ] || die "$1: se esperaba $2 y hay $got"; echo "  ok  $1"; }
check "todo es del migrador" 0 "SELECT (SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relowner <> 'stuvcx_migrator'::regrole) + (SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proowner <> 'stuvcx_migrator'::regrole)"
check "cada tabla de un espacio tiene aislamiento forzado" 0 "SELECT count(*) FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p') AND NOT (c.relrowsecurity AND c.relforcerowsecurity)"
check "la aplicación no ve nada sin un espacio" 0 "SET ROLE stuvcx_app; SELECT count(*) FROM member"
check "ninguna migración fallida" 0 "SELECT count(*) FROM flyway_schema_history WHERE NOT success"
sql -d stuvcx_restore -F ': ' <<'SQL'
SELECT '  espacios', count(*) FROM tenant UNION ALL SELECT '  personas', count(*) FROM member UNION ALL SELECT '  clientes', count(*) FROM customer
UNION ALL SELECT '  ventas', count(*) FROM sale UNION ALL SELECT '  operaciones de bancos', count(*) FROM bank_operation
UNION ALL SELECT '  versión del esquema', max(version::int) FROM flyway_schema_history WHERE version IS NOT NULL;
SELECT '  último cambio auditado', max(occurred_at) FROM audit_event;
SQL

if [ "$ACTIVATE" = 0 ]; then
  sql -c "DROP DATABASE stuvcx_restore WITH (FORCE)"
  echo "ensayo correcto: el respaldo sirve. La copia se borró y el servicio no se tocó."
  exit 0
fi

echo "== 3. Poner en uso =="
OLD="stuvcx_antes_$(date -u +%Y%m%d%H%M%S)"
docker compose stop cx-api
sql -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname IN ('stuvcx','stuvcx_restore')" >/dev/null
sql -1 -c "ALTER DATABASE stuvcx RENAME TO $OLD" -c "ALTER DATABASE stuvcx_restore RENAME TO stuvcx"
echo "base anterior conservada como $OLD"
docker compose up -d cx-api
for _ in $(seq 1 60); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q cx-api)")" = healthy ] && {
    echo "CX funciona con el respaldo. Cuando lo confirmes: docker compose exec postgres dropdb -U postgres $OLD"; exit 0; }
  sleep 5
done
echo "CX no arrancó con el respaldo. Para volver a la base anterior:" >&2
echo "  docker compose stop cx-api && docker compose exec postgres psql -U postgres -c 'ALTER DATABASE stuvcx RENAME TO stuvcx_fallida' -c 'ALTER DATABASE $OLD RENAME TO stuvcx' && docker compose up -d cx-api" >&2
exit 1
