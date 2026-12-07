# servidor1-core · Nodo 1 (us-east-1, t4g.small)

Ejecuta **Management API** (Kotlin/Spring WebFlux, JAR en imagen ARM64), **PostgreSQL 17**, **Redis 7** y el **Nginx de origen** (solo accesible desde el gateway). La autenticación (admin y clientes), planes y pagos viven aquí.

| Archivo | Destino en el nodo |
|---|---|
| `docker-compose.yml` | `/opt/stuvvion/docker-compose.yml` |
| `.env.example` | `/opt/stuvvion/.env` (`chmod 600`, valores reales) |
| `config/nginx.conf` | `/opt/stuvvion/config/nginx.conf` |
| `init/01-roles.sh` | `/opt/stuvvion/init/01-roles.sh` (crea roles `management_app`, `management_migrator`, solo lectura) |
| `scripts/*.sh` | `/opt/stuvvion/scripts/` |

## Paso a paso

1. Entra por SSM: `aws ssm start-session --target <node1-instance-id> --region us-east-1`.
2. Copia los archivos (desde S3 o `scp` por SSM; o clona el repo de infraestructura):
   ```bash
   sudo mkdir -p /opt/stuvvion/{config/certs,data/pg,data/redis,init,scripts}
   # con el repo clonado en ~/infra:
   sudo cp ~/infra/servidor1-core/docker-compose.yml /opt/stuvvion/
   sudo cp ~/infra/servidor1-core/config/nginx.conf /opt/stuvvion/config/
   sudo cp ~/infra/servidor1-core/init/* /opt/stuvvion/init/ && sudo cp ~/infra/servidor1-core/scripts/* /opt/stuvvion/scripts/
   sudo chown -R ubuntu:ubuntu /opt/stuvvion
   ```
3. Secretos: `cp .env.example /opt/stuvvion/.env`, rellénalo (`openssl rand -base64 32` por secreto) y `chmod 600`. `ADMIN_JWT_PRIVATE_KEY`: `openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 | openssl pkcs8 -topk8 -nocrypt` y pega el PEM en una línea (`\n`).
4. Certificado de origen: `sudo bash /opt/stuvvion/scripts/make-origin-cert.sh node1`; copia `/opt/stuvvion/config/certs/origin.crt` al gateway como `node1.crt`.
5. Primera imagen: haz un push de etiqueta `v1.0.0` en el repo de Management (CI) o, manualmente, construye y sube la imagen ARM64 a ECR (ver `ci-cd/README-ci-cd.md`).
6. Levantar: `cd /opt/stuvvion && sudo -u ubuntu ./scripts/deploy.sh 1.0.0` (hace login a ECR, `pull`, `up -d` y espera `healthy`).
7. Respaldos: `.env` con `NODE_NAME=node1`, `BACKUP_DATABASES=management`; `sudo bash ~/infra/comun/install-backup-cron.sh`.
8. Primer superadmin: define `MANAGEMENT_SUPERADMIN_EMAIL` en `.env` y `docker compose up -d management-api`; el arranque promueve esa cuenta (o el primer admin queda como superadmin). Después entra a `https://manager.<dominio>` y activa 2FA.

## Verificación

```bash
docker compose ps                                   # todos healthy
curl -fs http://127.0.0.1:80/healthz                # ok
docker compose exec management-api curl -fs localhost:8080/actuator/health/readiness
docker stats --no-stream                            # RAM < 1.5 GB
```

## Operación y reversión

| Tarea | Comando |
|---|---|
| Desplegar versión | `./scripts/deploy.sh <tag>` |
| **Revertir** | `./scripts/deploy.sh <tag-anterior>` (las migraciones Flyway son aditivas; no se revierten) |
| Logs | `docker compose logs -f --tail=200 management-api` |
| Restaurar copia (prueba) | `./scripts/restore-db.sh db/node1/management-<fecha>.sql.gz` |

## Notas

- `/actuator/**` no se expone por el proxy; Prometheus (si lo añades) debe correr en el mismo nodo con Basic Auth (`METRICS_PASSWORD`).
- `OPENAPI_ENABLED=false` e `IMPERSONATION_REQUIRE_APPROVAL=true` están fijos en el compose de producción.
- Estado: escrito; no ejecutado. Los nombres de variables salen del `docker-compose.prod.yml` de Management; contrástalos si cambia.
