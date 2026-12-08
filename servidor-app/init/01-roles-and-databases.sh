#!/bin/bash
# Runs ONCE, when the PostgreSQL volume is first created (docker-entrypoint-initdb.d).
# Creates three databases and least-privilege roles. Table grants are applied later by each app's migrations.
set -euo pipefail
: "${DB_MIGRATOR_PASSWORD:?}" "${DB_APP_PASSWORD:?}" "${DB_READONLY_PASSWORD:?}"
: "${COMMERCE_DB_APP_PASSWORD:?}" "${COMMERCE_DB_MIGRATOR_PASSWORD:?}" "${CMS_DB_PASSWORD:?}"

psql -v ON_ERROR_STOP=1 --username postgres <<SQL
CREATE ROLE management_migrator LOGIN PASSWORD '${DB_MIGRATOR_PASSWORD}';
CREATE ROLE management_app      LOGIN PASSWORD '${DB_APP_PASSWORD}';
CREATE ROLE management_readonly LOGIN PASSWORD '${DB_READONLY_PASSWORD}';
CREATE ROLE stuvcommerce_migrator LOGIN PASSWORD '${COMMERCE_DB_MIGRATOR_PASSWORD}';
CREATE ROLE stuvcommerce_app      LOGIN PASSWORD '${COMMERCE_DB_APP_PASSWORD}';
CREATE ROLE stuvgraph_app         LOGIN PASSWORD '${CMS_DB_PASSWORD}';

CREATE DATABASE management  OWNER management_migrator;
CREATE DATABASE stuvcommerce OWNER stuvcommerce_migrator;
CREATE DATABASE stuvgraph   OWNER stuvgraph_app;

REVOKE ALL ON DATABASE management   FROM PUBLIC;
REVOKE ALL ON DATABASE stuvcommerce FROM PUBLIC;
REVOKE ALL ON DATABASE stuvgraph    FROM PUBLIC;

GRANT CONNECT ON DATABASE management   TO management_app, management_readonly;
GRANT CONNECT ON DATABASE stuvcommerce TO stuvcommerce_app;
GRANT CONNECT ON DATABASE stuvgraph    TO stuvgraph_app;
SQL

psql -v ON_ERROR_STOP=1 --username postgres --dbname management <<SQL
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT pg_monitor TO management_readonly;
ALTER ROLE management_app SET statement_timeout = '5s';
ALTER ROLE management_app SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE management_app SET lock_timeout = '3s';
ALTER ROLE management_readonly SET statement_timeout = '30s';
SQL
