#!/bin/bash
# Creates the two application databases and their roles on first start (docker-entrypoint-initdb.d). Passwords come from the container env.
set -euo pipefail
psql -v ON_ERROR_STOP=1 --username postgres <<SQL
CREATE ROLE stuvcommerce_migrator LOGIN PASSWORD '${COMMERCE_DB_MIGRATOR_PASSWORD}';
CREATE ROLE stuvcommerce_app      LOGIN PASSWORD '${COMMERCE_DB_APP_PASSWORD}';
CREATE ROLE stuvgraph_app         LOGIN PASSWORD '${CMS_DB_PASSWORD}';
CREATE DATABASE stuvcommerce OWNER stuvcommerce_migrator;
CREATE DATABASE stuvgraph    OWNER stuvgraph_app;
REVOKE ALL ON DATABASE stuvcommerce FROM PUBLIC;
REVOKE ALL ON DATABASE stuvgraph    FROM PUBLIC;
GRANT CONNECT ON DATABASE stuvcommerce TO stuvcommerce_app;
SQL
# Runtime role may only use schemas created by migrations; afterMigrate__grants.sql grants table rights (stuvcommerce_app).
