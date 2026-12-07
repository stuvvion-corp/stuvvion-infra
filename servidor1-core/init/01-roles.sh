#!/bin/bash
# Executed ONCE when the Postgres volume is created (docker-entrypoint-initdb.d).
# Creates the least-privilege roles. Table permissions are applied by Flyway (afterMigrate__grants.sql).
set -euo pipefail
: "${DB_MIGRATOR_PASSWORD:?}" "${DB_APP_PASSWORD:?}" "${DB_READONLY_PASSWORD:?}"
DB="${POSTGRES_DB:-management}"
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$DB" \
  -v migrator_password="$DB_MIGRATOR_PASSWORD" -v app_password="$DB_APP_PASSWORD" \
  -v readonly_password="$DB_READONLY_PASSWORD" -v dbname="$DB" <<'SQL'
CREATE ROLE management_migrator LOGIN PASSWORD :'migrator_password';
CREATE ROLE management_app      LOGIN PASSWORD :'app_password';
CREATE ROLE management_readonly LOGIN PASSWORD :'readonly_password';
GRANT pg_monitor TO management_readonly;
GRANT CONNECT ON DATABASE :"dbname" TO management_migrator, management_app, management_readonly;
GRANT CREATE ON DATABASE :"dbname" TO management_migrator;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
ALTER ROLE management_app SET statement_timeout = '5s';
ALTER ROLE management_app SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE management_app SET lock_timeout = '3s';
ALTER ROLE management_readonly SET statement_timeout = '30s';
SQL