# servidor2-apps · Nodo 2 (us-east-2, t4g.small)

Ejecuta **StuvCommerce API** (Kotlin/Spring), **StuvGraph CMS** (Laravel + worker de colas), **PostgreSQL 17** (bases `stuvcommerce` y `stuvgraph`), **Redis** y el Nginx de origen. Ambas apps validan identidad, plan y pagos contra Management (nodo 1) vía JWKS y cuenta de servicio.

| Archivo | Destino |
|---|---|
| `docker-compose.yml`, `.env.example` (→ `.env`) | `/opt/stuvvion/` |
| `config/nginx.conf` | `/opt/stuvvion/config/` |
| `init/01-databases.sh` | `/opt/stuvvion/init/` (roles y bases, solo en el primer arranque) |
| `scripts/*.sh` | `/opt/stuvvion/scripts/` |
| `management-standby.env.example` | solo si usas el perfil `failover` |

## Paso a paso

1. SSM al nodo 2 (`--region us-east-2`) y crea carpetas: `sudo mkdir -p /opt/stuvvion/{config/certs,data/pg,data/redis,init,scripts}`; copia archivos y `chown -R ubuntu:ubuntu /opt/stuvvion`.
2. **Cuenta de servicio de StuvCommerce:** en Manager → *Cuentas de servicio* crea `stuvvion-stuvcommerce` (app `stuvcommerce`, permisos que necesite: entitlements/usage) y copia el secreto (se muestra una vez) a `MANAGEMENT_CLIENT_SECRET`.
3. `.env`: rellena `.env.example` (`chmod 600`). `CMS_APP_KEY` = `php artisan key:generate --show` del repo del CMS.
4. Certificado de origen: `sudo bash scripts/make-origin-cert.sh node2` y copia `origin.crt` al gateway como `node2.crt`.
5. Imágenes: etiquetas en `COMMERCE_TAG` / `CMS_TAG`; despliega `./scripts/deploy.sh commerce 1.0.0` y `./scripts/deploy.sh cms 1.0.0`.
6. Migraciones: StuvCommerce migra con Flyway al arrancar (V1 + V2 esquemas por contexto). StuvGraph ejecuta `php artisan migrate --force` por `AUTORUN_ENABLED=true` en el contenedor `cms`.
7. Respaldos: `.env` con `NODE_NAME=node2`, `BACKUP_DATABASES="stuvcommerce stuvgraph"`; `install-backup-cron.sh`.

## Verificación

```bash
docker compose ps
curl -fs http://127.0.0.1/healthz
docker compose exec commerce-api curl -fs localhost:8080/actuator/health/readiness
docker compose exec cms curl -fs localhost:8080/up
```

## Memoria (2 GB + 2 GB swap)

96 + 512 + 320 + 160 + 384 + 128 = 1600 MB de límites; si RAM+swap > 85 % sostenido, sube a t4g.medium (AUD-01 del Excel).

## Perfiles opcionales

- `failover`: API de Management en espera. Requiere que el nodo 2 llegue a PostgreSQL del nodo 1 por **TLS** (habilitar `ssl=on` en Postgres y `enable_pg_replica_access=true` en Terraform). **No forma parte del despliegue por defecto y no se ha probado.**
- Réplica de lectura de Management: pendiente de definir; no incluida para no abrir 5432 sin necesidad.

Estado: escrito; no ejecutado.
