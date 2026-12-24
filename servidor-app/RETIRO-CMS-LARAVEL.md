# Retirar el CMS Laravel (`stuvgraph-cms`)

`cms.stuvvion.com` pasa a servirse solo con `graph-api` (Spring Boot). El panel es Studio (`studio.stuvvion.com`).
Nada de esto borra datos: la base `stuvgraph`, los archivos de `/opt/stuvvion/data/cms-storage` y las imágenes de ECR se conservan.

| Ruta de `cms.stuvvion.com` | Antes | Después |
|---|---|---|
| `/v2/…`, `/v2/graphql` | graph-api | graph-api (sin cambios) |
| `/api/v1/{posts,pages,legals,categories,cpt-entries}` | Laravel | graph-api, mismos ids y forma (solo lectura) |
| `/storage/{id}/{archivo}` | Laravel | graph-api, archivo importado en S3 |
| `/up`, `/api/v1/health` | Laravel | estado de graph-api |
| Otras de `/api` y `/graphql` | Laravel | `410` con la ruta nueva |
| `/` y panel antiguo | Laravel | redirección a Studio |

**Se pierde sin sustituto:** observabilidad (`/api/observability/*`), analítica SEO y Search Console. Expórtalo antes si lo usas.

## Antes de empezar

1. PR 18 de `stuvgraph-api` fusionado y desplegado. Sin él, las URLs `/storage/…` darían 404 y la importación sobrescribiría lo editado en Studio.
2. ¿Alguien usa todavía el CMS antiguo? Deben salir solo comprobaciones de estado: [Servidor]

```bash
cd /opt/stuvvion
docker compose logs --since 168h nginx 2>/dev/null | grep -oE '"(GET|POST|PUT|PATCH|DELETE) /(api|graphql|storage)[^ ?"]*' | grep -v '/v2/' | sort | uniq -c | sort -rn | head -30
```

El log de Nginx es común a todos los dominios: `/api/v1/tenant`, `/api/v1/auth` y similares son de Management.

## 1. Respaldo [Servidor]

```bash
sudo -iu ubuntu
cd /opt/stuvvion && mkdir -p backups
D=$(date +%Y%m%d-%H%M)
for f in .env docker-compose.yml config/nginx.conf; do cp "$f" "$f.bak-$D"; done
docker compose exec -T postgres pg_dump -U postgres -Fc stuvgraph     > backups/stuvgraph-laravel-$D.dump
docker compose exec -T postgres pg_dump -U postgres -Fc stuvgraph_api > backups/stuvgraph_api-$D.dump
sudo tar czf backups/cms-storage-$D.tgz -C /opt/stuvvion/data cms-storage
ls -lh backups | tail -4
```

Los tres archivos deben tener tamaño mayor que cero. No sigas si alguno está vacío.

## 2. Traer lo que falte del CMS antiguo [Servidor]

`IMPORT_ONLY_MISSING=true` crea solo lo que no existe en StuvGraph 2: respeta lo editado y lo borrado en Studio. **No repitas la importación sin esa opción.**

```bash
export LEGACY_DB_PASSWORD="$(grep '^CMS_DB_PASSWORD=' .env | tail -1 | cut -d= -f2-)"
docker compose --profile stuvgraph2 run --rm --no-deps -e STUVGRAPH_IMPORT_ENABLED=true -e IMPORT_ONLY_MISSING=true -e LEGACY_DB_PASSWORD -v /opt/stuvvion/data/cms-storage:/legacy-storage:ro graph-api 2>&1 | tee /tmp/import-final.txt
echo "Código de salida: ${PIPESTATUS[0]}"
unset LEGACY_DB_PASSWORD
sed -n '/INFORME DE IMPORTACIÓN/,$p' /tmp/import-final.txt
```

Continúa solo con código `0`. Con `3`, revisa `warnings` del informe: no contiene secretos.

## 3. Copiar los archivos nuevos y recargar

Sube `servidor-app/` al bucket como en `STUVGRAPH-API-DESPLIEGUE.md` y cópialo al servidor. Después: [Servidor]

```bash
cd /opt/stuvvion
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
docker compose config -q && docker compose up -d --no-deps --force-recreate nginx
docker compose exec nginx nginx -t
```

Se recrea Nginx (corte de unos segundos) para que monte el archivo nuevo.

## 4. Comprobar con Laravel todavía en marcha [Mac]

```bash
for p in /up /v2/openapi.json /api/v1/posts /graphql /; do printf '%s %s\n' "$(curl -s -o /dev/null -w '%{http_code}' https://cms.stuvvion.com$p)" "$p"; done
```

Esperado: `200`, `200`, `401` (pide clave), `410` y `302`. Abre también la web y Studio, y una imagen antigua si la hay.

## 5. Detener Laravel [Servidor]

```bash
docker compose --profile cms-legacy stop cms-scheduler cms-queue cms redis-apps
docker compose ps --format '{{.Service}} {{.Status}}'
```

Libera unos 960 MB de límite de memoria. Deja `CMS_*` y `REDIS_APPS_PASSWORD` en `.env`: Compose los exige aunque el perfil esté apagado.

## Eliminado de la infraestructura

Los servicios `cms`, `cms-queue`, `cms-scheduler` y `redis-apps` ya no están en `docker-compose.yml` ni en `deploy.sh`. Para quitar los contenedores de un servidor que aún tiene el archivo anterior:

```bash
cd /opt/stuvvion
docker compose --profile cms-legacy rm -sf cms-scheduler cms-queue cms redis-apps
docker images --format '{{.Repository}}:{{.Tag}}' | grep /stuvgraph-cms: | xargs -r docker image rm
```

Se conservan la base `stuvgraph`, `/opt/stuvvion/data/cms-storage`, las imágenes en ECR y la variable `CMS_DB_PASSWORD`.

## Volver atrás [Servidor]

Hay que recuperar `docker-compose.yml` y `config/nginx.conf` anteriores (del historial de git o de los `.antes`) y las variables `CMS_*` y `REDIS_APPS_PASSWORD` en `.env`. Después:

```bash
docker compose --profile cms-legacy up -d redis-apps cms cms-queue cms-scheduler
docker compose up -d --no-deps --force-recreate nginx
```
