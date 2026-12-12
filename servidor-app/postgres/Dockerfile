# PostgreSQL 17 (misma imagen Alpine de siempre) + extensión pgvector para StuvGraph 2.
# Se construye EN el nodo con `docker compose build postgres` (no hay imagen oficial Alpine de pgvector).
# Se mantiene Alpine a propósito: cambiar a la imagen Debian (pgvector/pgvector:pg17) cambia la libc y obligaría
# a reindexar todas las bases existentes por las intercalaciones (collations).
FROM postgres:17-alpine
ARG PGVECTOR_VERSION=0.8.7
RUN apk add --no-cache --virtual .build-deps git build-base \
 && git clone --branch "v${PGVECTOR_VERSION}" --depth 1 https://github.com/pgvector/pgvector.git /tmp/pgvector \
 && cd /tmp/pgvector \
 && make with_llvm=no OPTFLAGS="" \
 && make with_llvm=no install \
 && cd / && rm -rf /tmp/pgvector \
 && apk del .build-deps
