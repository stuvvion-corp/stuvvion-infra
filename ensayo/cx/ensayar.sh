#!/usr/bin/env bash
# Ensayo del despliegue de STUV Enterprise CX en este equipo, con los mismos archivos que irán al servidor:
# base nueva → API y web → proxy con HTTPS → recorrido del MVP → respaldo → pérdida de la base → restauración → recorrido otra vez.
# No usa AWS ni toca ningún servidor. Todo queda en una carpeta temporal y en contenedores propios, que borra al terminar.
#
#   ensayo/cx/ensayar.sh <carpeta de stuv-enterprise-cx> <imagen de la API> <imagen de la web> [--conservar]
#
# Imágenes:  docker build -t cx-api:ensayo ../stuv-enterprise-cx
#            (cd ../stuv-enterprise-cx-app/webApp && npm ci && npm run screens && npm run build && cd .. && docker build -t cx-web:ensayo .)
# Requisitos: docker con compose, java, openssl, curl, sudo. GRADLE_ARGS añade opciones a gradlew (por ejemplo -PjavaVersion=21).
set -euo pipefail
[ $# -ge 3 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[ ! -e /opt/stuvvion ] || { echo "Este equipo tiene /opt/stuvvion: parece el servidor. El ensayo no se ejecuta ahí." >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"; INFRA="$(cd "$HERE/../.." && pwd)"; CX="$(cd "$1" && pwd)"; API="$2"; WEB="$3"; KEEP="${4:-}"
WORK="$(mktemp -d)"; export STUVVION_DIR="$WORK/servidor-app" COMPOSE_PROJECT_NAME=cx-ensayo
cp -R "$INFRA/servidor-app" "$WORK/"; mkdir -p "$WORK/ensayo" "$WORK/s3" "$WORK/bin" "$STUVVION_DIR/certs/live/ensayo.test"; cp -R "$HERE" "$WORK/ensayo/cx"
cp "$INFRA/comun/backup-db.sh" "$STUVVION_DIR/scripts/"
cd "$STUVVION_DIR"
finish() {
  local code=$?
  [ $code = 0 ] || { echo "== El ensayo falló. Últimas líneas de CX ==" >&2; docker compose logs --tail=40 cx-api nginx postgres >&2 || true; }
  if [ "$KEEP" = --conservar ]; then echo "Se conserva en $WORK (docker compose -p cx-ensayo down -v para borrarlo)"
  else docker compose down -v --remove-orphans >/dev/null 2>&1 || true; sudo rm -rf "$WORK"; fi
  exit $code
}
trap finish EXIT
step() { printf '\n== %s ==\n' "$1"; }
ok() { echo "  ok  $1"; }

step "Preparar archivos, secretos y certificado de un solo uso"
hex() { openssl rand -hex 32; }
ORG1="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen | tr A-Z a-z)"; ORG2="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen | tr A-Z a-z)"
sed 's/your-domain\.com/ensayo.test/g' .env.example > .env
for v in DB_SUPERUSER_PASSWORD DB_MIGRATOR_PASSWORD DB_APP_PASSWORD DB_READONLY_PASSWORD COMMERCE_DB_APP_PASSWORD COMMERCE_DB_MIGRATOR_PASSWORD CMS_DB_PASSWORD REDIS_MGMT_PASSWORD METRICS_PASSWORD \
  ADMIN_JWT_PRIVATE_KEY ADMIN_MFA_ENCRYPTION_KEY MANAGEMENT_CLIENT_SECRET SMTP_PASSWORD STUVGRAPH_API_DB_APP_PASSWORD STUVGRAPH_API_DB_MIGRATOR_PASSWORD CX_DB_APP_PASSWORD CX_DB_MIGRATOR_PASSWORD; do echo "$v=$(hex)" >> .env; done
cat >> .env <<ENV
COMPOSE_FILE=docker-compose.yml:../ensayo/cx/compose.ensayo.yml
COMPOSE_PROFILES=single-node,stuvcx
ECR_REGISTRY=ensayo.local
CX_TAG=1.0.0
CX_WEB_TAG=1.0.0
CX_ENCRYPTION_KEY=$(openssl rand -base64 32)
CX_ALLOWED_ORGANIZATIONS=$ORG1,$ORG2
SMTP_HOST=correo.invalid
BACKUP_BUCKET=ensayo
BACKUP_DATABASES="management stuvcx"
ENV
export COMPOSE_FILE=docker-compose.yml:../ensayo/cx/compose.ensayo.yml
docker tag "$API" ensayo.local/stuvvion/stuv-enterprise-cx:1.0.0; docker tag "$WEB" ensayo.local/stuvvion/stuv-enterprise-cx-web:1.0.0
sed -i.bak 's/your-domain\.com/ensayo.test/g' config/nginx.conf
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=ensayo.test -addext "subjectAltName=DNS:*.ensayo.test,DNS:cx.localhost" -keyout certs/live/ensayo.test/privkey.pem -out certs/live/ensayo.test/fullchain.pem 2>/dev/null
sed -i.bak 's/server_name cx.ensayo.test;/server_name cx.ensayo.test cx.localhost;/' config/nginx.conf
# Un «aws» de mentira: S3 es una carpeta.
cat > "$WORK/bin/aws" <<AWS
#!/usr/bin/env bash
set -euo pipefail
[ "\$1 \$2" = "s3 cp" ] || { echo "aws simulado: \$*" >&2; exit 1; }
path() { case "\$1" in s3://*) echo "$WORK/s3/\${1#s3://}";; *) echo "\$1";; esac; }
mkdir -p "\$(dirname "\$(path "\$4")")"; cp "\$(path "\$3")" "\$(path "\$4")"
AWS
chmod +x "$WORK/bin/aws" scripts/*.sh; export PATH="$WORK/bin:$PATH"
docker compose config -q

step "Base nueva, como en un servidor nuevo"
docker compose up -d --wait postgres
./scripts/cx-db.sh; ./scripts/cx-db.sh
ok "cx-db.sh se puede repetir"

step "API, web y proxy"
docker compose up -d --wait cx-api cx-web nginx
docker compose exec -T nginx nginx -t 2>&1 | tail -1

URL=https://cx.localhost
code() { curl -sk --resolve cx.localhost:443:127.0.0.1 -o /dev/null -w '%{http_code}' "$@" || true; }
expect() { local want="$1" name="$2"; shift 2; local got; got="$(code "$@")"; [ "$got" = "$want" ] || { echo "$name: se esperaba $want y respondió $got" >&2; exit 1; }; ok "$name ($got)"; }
routes() {
  expect 200 "web" "$URL/"
  expect 200 "configuración de la web" "$URL/config.js"
  expect 200 "salud para el monitor" "$URL/actuator/health"
  expect 401 "API sin sesión" "$URL/api/v1/customers"
  expect 404 "página pública inexistente" "$URL/p/no-existe"
  expect 401 "entrega de archivos sin clave" -X POST --data x "$URL/intake/v1/files?name=x.csv"
  expect 404 "enlace de un envío inexistente" "$URL/m/$ORG1"
  expect 400 "entrada con la cuenta de la empresa" -X POST -H 'Content-Type: application/json' --data '{}' "$URL/public/sso/start"
  # El saludo de WebSocket va por HTTP/1.1 y deja la conexión abierta: a los 3 s se corta.
  expect 101 "conexión en vivo" --http1.1 -m 3 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: ZW5zYXlvZW5zYXlvZW5zYQ==' "$URL/api/v1/realtime"
  expect 404 "métricas cerradas" "$URL/actuator/prometheus"
  expect 404 "nodo de voz cerrado" "$URL/internal/telephony/directory"
  head -c 27262977 /dev/zero > "$WORK/grande"
  expect 413 "archivo de más de 26 MB" -X POST --data-binary "@$WORK/grande" "$URL/api/v1/ingestion/files?name=x.csv"
}
routes

flow() { (cd "$CX" && ./gradlew ${GRADLE_ARGS:-} -q --console=plain mvpFlow "-Purl=$URL" "-Porganization=$1"); }
step "Recorrido del MVP por el proxy"
flow "$ORG1"
docker stats --no-stream --format "  {{.Name}}: {{.MemUsage}}" | grep cx-

step "Respaldo"
docker compose exec -T cx-api sh -c 'echo adjunto > /data/attachments/prueba.txt'
./scripts/backup-db.sh
DUMP="$(cd "$WORK/s3/ensayo" && ls db/db/stuvcx-*.sql.gz)"; ARCHIVE="$(cd "$WORK/s3/ensayo" && ls db/db/cx-files-*.tar.gz)"

# Huella de cada tabla: filas y contenido, sin depender del orden.
prints() { docker compose exec -T postgres psql -qXAt -U postgres -d stuvcx -v ON_ERROR_STOP=1 <<'SQL'
SELECT format('SELECT %L, count(*), md5(coalesce(string_agg(md5(t::text), '''' ORDER BY md5(t::text)), '''')) FROM %I t;', relname, relname)
FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' ORDER BY relname \gexec
SQL
}

step "Ensayo de restauración con el servicio en marcha"
./scripts/cx-restore.sh "$DUMP"
expect 200 "el servicio siguió en marcha" "$URL/actuator/health"

step "Desastre: se pierden la base y los archivos"
docker compose stop cx-api   # con el servicio detenido, la copia y la huella corresponden al mismo instante
docker compose exec -T postgres pg_dump -U postgres -d stuvcx --no-owner --format=plain | gzip > "$WORK/ultimo.sql.gz"
prints > "$WORK/antes"
docker compose down -v; sudo rm -rf data/cx
docker compose up -d --wait postgres
./scripts/cx-db.sh
START=$(date +%s)
./scripts/cx-restore.sh "$WORK/ultimo.sql.gz" --activar
./scripts/cx-restore.sh --archivos "$ARCHIVE"
echo "  restaurado en $(($(date +%s) - START)) s"
docker compose exec -T cx-api cat /data/attachments/prueba.txt | grep -qx adjunto && ok "adjuntos repuestos"
docker compose stop cx-api; prints > "$WORK/despues"; docker compose up -d --wait cx-api nginx cx-web
# Al arrancar, CX vuelve a registrar sus permisos en el historial de migraciones y sigue sus tareas periódicas: esas tablas pueden cambiar.
diff "$WORK/antes" "$WORK/despues" > "$WORK/diferencias" || { echo "tablas que cambiaron:"; cat "$WORK/diferencias"; exit 1; }
ok "$(wc -l < "$WORK/antes" | tr -d ' ') tablas idénticas, $(awk -F'|' '{s+=$2} END {print s}' "$WORK/antes") filas"

step "El servicio restaurado funciona"
routes
flow "$ORG2"
printf '\nENSAYO CORRECTO\n'
