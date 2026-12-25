#!/usr/bin/env bash
# Prepara el servidor para STUV Enterprise CX: base `stuvcx` con sus dos roles y la carpeta de datos. Se puede repetir: no borra nada.
# El migrador es dueño de las tablas y la aplicación no: de eso depende el aislamiento entre espacios (RLS).
# Uso, en el servidor como ubuntu:  ./scripts/cx-db.sh      (repetirlo tras rotar las contraseñas las actualiza)
set -euo pipefail
cd "${STUVVION_DIR:-/opt/stuvvion}"
set -a; . ./.env; set +a
: "${CX_DB_APP_PASSWORD:?falta en .env o en SSM}" "${CX_DB_MIGRATOR_PASSWORD:?falta en .env o en SSM}"

# Los valores van por la entrada estándar, no en la línea de comandos. Los de `openssl rand -hex 32` no necesitan escaparse; otros se rechazan.
for v in "$CX_DB_APP_PASSWORD" "$CX_DB_MIGRATOR_PASSWORD"; do
  [[ "$v" =~ ^[A-Za-z0-9+/=_-]{16,}$ ]] || { echo "Las contraseñas de CX deben ser de 16 o más letras y números: openssl rand -hex 32" >&2; exit 2; }
done
{
  printf "\\\\set app '%s'\n\\\\set migrator '%s'\n" "$CX_DB_APP_PASSWORD" "$CX_DB_MIGRATOR_PASSWORD"
  cat <<'SQL'
SELECT 'CREATE ROLE stuvcx_migrator' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'stuvcx_migrator') \gexec
SELECT 'CREATE ROLE stuvcx_app' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'stuvcx_app') \gexec
SET log_min_duration_statement = -1;
ALTER ROLE stuvcx_migrator LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'migrator';
ALTER ROLE stuvcx_app LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'app';
ALTER ROLE stuvcx_app SET statement_timeout = '10s';
ALTER ROLE stuvcx_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE stuvcx_app SET lock_timeout = '5s';
SELECT 'CREATE DATABASE stuvcx OWNER stuvcx_migrator' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'stuvcx') \gexec
REVOKE ALL ON DATABASE stuvcx FROM PUBLIC;
GRANT CONNECT ON DATABASE stuvcx TO stuvcx_app;
\connect stuvcx
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuvcx_migrator;
SQL
} | docker compose exec -T postgres psql -qX -U postgres -v ON_ERROR_STOP=1

sudo install -d -m 750 -o 10001 -g 10001 data/cx data/cx/attachments data/cx/keys
echo "base stuvcx y carpeta data/cx listas"
