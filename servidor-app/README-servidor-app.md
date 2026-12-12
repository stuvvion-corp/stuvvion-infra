# servidor-app · Nodo APP (us-east-1)

Ejecuta **Nginx** (único puerto público, TLS Let's Encrypt, routing por host y front-ends estáticos), **Management API**, **StuvCommerce API**, **StuvGraph CMS** + cola y **dos Redis**.

El mismo `docker-compose.yml` sirve para las dos fases. Lo que cambia es el perfil que se activa en `.env`:

| Fase | `enable_db_node` | Instancia | `COMPOSE_PROFILES` | PostgreSQL y Kuma |
|---|---|---|---|---|
| 1 (actual) | `false` | t4g.large, 8 GB | `single-node` | en este nodo |
| 2 | `true` | t4g.medium, 4 GB | vacío | en el nodo DB (`10.10.2.10`) |

| Archivo | Destino en el nodo |
|---|---|
| `docker-compose.yml` | `/opt/stuvvion/docker-compose.yml` |
| `init/01-roles-and-databases.sh` | `/opt/stuvvion/init/` (PostgreSQL lo ejecuta una vez, en fase 1) |
| `init/02-stuvgraph-api.sh` | `/opt/stuvvion/init/` (base `stuvgraph_api` + pgvector; en un servidor ya creado se ejecuta a mano, ver `STUVGRAPH-API-DESPLIEGUE.md`) |
| `postgres/Dockerfile` | `/opt/stuvvion/postgres/` (PostgreSQL 17 Alpine + pgvector; `docker build -t stuvvion/postgres-pgvector:17 /opt/stuvvion/postgres` y `POSTGRES_IMAGE` en `.env`) |
| `.env.example` | `/opt/stuvvion/.env` (`chmod 600`, valores reales) |
| `config/nginx.conf` | `/opt/stuvvion/config/nginx.conf` |
| `scripts/*.sh` | `/opt/stuvvion/scripts/` |

## Pasos (fase 1)

1. Entra por SSM (`aws ssm start-session --target <app-instance-id> --region us-east-1`). Verifica el bootstrap (`comun/README-comun.md`).
2. Crea carpetas y copia archivos: `sudo mkdir -p /opt/stuvvion/{static,acme,init,scripts,config,data/pg,data/redis-mgmt,data/redis-apps,data/uptime-kuma}` y `sudo chown -R ubuntu:ubuntu /opt/stuvvion`.
3. Crea `.env` desde `.env.example`. Deja `COMPOSE_PROFILES=single-node` y `DB_HOST=postgres`. Genera secretos con `openssl rand -base64 32`.
4. Levanta PostgreSQL, Kuma y las apps, pero no Nginx (necesita el certificado):
   `cd /opt/stuvvion && docker compose up -d postgres uptime-kuma management-api commerce-api cms cms-queue redis-mgmt redis-apps`
5. Confirma que PostgreSQL creó las tres bases: `docker compose exec postgres psql -U postgres -c '\l'`.
6. Emite el certificado (detiene y vuelve a levantar Nginx): `sudo bash scripts/issue-cert.sh your-domain.com ops@your-domain.com`.
7. Publica los front-ends: `./scripts/deploy-static.sh manager <release>` y `./scripts/deploy-static.sh website <release>`.
8. DNS: registros A de api, shop, cms, manager y www hacia la IP elástica (`terraform output app_public_ip`).
9. Respaldo: `sudo bash ~/infra/comun/install-backup-cron.sh`. Prueba una restauración con `restore-db.sh`.

## Verificación

```bash
docker compose ps                                              # todos healthy
curl -fsI https://api.<dominio>/actuator/health/readiness      # 200
docker stats --no-stream                                       # RAM dentro de los límites
free -h && vmstat 1 10                                         # swap sin uso sostenido
```

## Operación

| Tarea | Comando |
|---|---|
| Desplegar una app | `./scripts/deploy.sh management-api <tag>` (o `commerce-api`, `cms`) |
| Revertir | `./scripts/deploy.sh <servicio> <tag-anterior>` (migraciones Flyway aditivas) |
| Pasar a fase 2 | `docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md` |
| Secretos fuera del disco (SSM) | `docs/SECRETS_SSM.md`: `config.env` + `secrets.list` → `/run/stuvvion/env`; `.env` pasa a ser un enlace |

## Notas

- Redis tiene AOF; `redis-mgmt` usa `allkeys-lru` (caché) y `redis-apps` usa `noeviction` (colas de CMS).
- Si `COMPOSE_PROFILES` está vacío, `docker compose` no levanta PostgreSQL ni Kuma: así funciona la fase 2.
- El perfil `failover` de la v3.0 no está en esta versión: requería TLS en PostgreSQL y no estaba probado.
- Estado: escrito, no ejecutado. Valida con `docker compose config -q` antes del primer arranque.
