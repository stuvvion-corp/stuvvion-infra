#!/bin/bash
# Runs ONCE, when the PostgreSQL volume is first created, after 02-stuvgraph-api.sh.
# Facturación electrónica: base `einvoicing` con UN rol (el servicio ejecuta Flyway y la app con el mismo usuario; esquema `einvoicing`).
# En un servidor YA inicializado este script no se vuelve a ejecutar: usa los pasos manuales de EINVOICING-DESPLIEGUE.md.
set -euo pipefail
# docker-compose.yml no pasa esta variable a PostgreSQL (hacerlo recrearía el contenedor en uso). Sin ella no se crea la base, pero un servidor nuevo arranca.
if [ -z "${EINVOICING_DB_PASSWORD:-}" ]; then
  echo "03-einvoicing: sin EINVOICING_DB_PASSWORD; crea la base con los pasos de EINVOICING-DESPLIEGUE.md"
else
psql -v ON_ERROR_STOP=1 --username postgres <<SQL
CREATE ROLE einvoicing_app LOGIN PASSWORD '${EINVOICING_DB_PASSWORD}';
CREATE DATABASE einvoicing OWNER einvoicing_app;
REVOKE ALL ON DATABASE einvoicing FROM PUBLIC;
GRANT CONNECT ON DATABASE einvoicing TO einvoicing_app;
SQL

psql -v ON_ERROR_STOP=1 --username postgres --dbname einvoicing <<SQL
REVOKE ALL ON SCHEMA public FROM PUBLIC;
ALTER ROLE einvoicing_app SET idle_in_transaction_session_timeout = '30s';
SQL
fi
