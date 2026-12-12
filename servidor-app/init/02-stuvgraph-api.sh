#!/bin/bash
# Runs ONCE, when the PostgreSQL volume is first created (docker-entrypoint-initdb.d), after 01-roles-and-databases.sh.
# StuvGraph 2 (stuvgraph-api): base propia, rol migrador (propietario) y rol de aplicación con solo CONNECT.
# Los permisos sobre tablas los concede la app (Flyway afterMigrate__grants.sql). pgvector la crea el superusuario
# porque la extensión no es "trusted". En un servidor YA inicializado, ejecutar los pasos manuales de
# servidor-app/STUVGRAPH-API-DESPLIEGUE.md (este script no se vuelve a ejecutar).
set -euo pipefail
: "${STUVGRAPH_API_DB_APP_PASSWORD:?}" "${STUVGRAPH_API_DB_MIGRATOR_PASSWORD:?}"

psql -v ON_ERROR_STOP=1 --username postgres <<SQL
CREATE ROLE stuvgraph_api_migrator LOGIN PASSWORD '${STUVGRAPH_API_DB_MIGRATOR_PASSWORD}';
CREATE ROLE stuvgraph_api_app      LOGIN PASSWORD '${STUVGRAPH_API_DB_APP_PASSWORD}';
CREATE DATABASE stuvgraph_api OWNER stuvgraph_api_migrator;
REVOKE ALL ON DATABASE stuvgraph_api FROM PUBLIC;
GRANT CONNECT ON DATABASE stuvgraph_api TO stuvgraph_api_app;
SQL

psql -v ON_ERROR_STOP=1 --username postgres --dbname stuvgraph_api <<SQL
CREATE EXTENSION IF NOT EXISTS vector;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuvgraph_api_migrator;
ALTER ROLE stuvgraph_api_app SET statement_timeout = '10s';
ALTER ROLE stuvgraph_api_app SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE stuvgraph_api_app SET lock_timeout = '3s';
SQL
