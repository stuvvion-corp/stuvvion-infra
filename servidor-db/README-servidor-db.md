# servidor-db · Nodo DB (solo modo split, fase 2)

Este nodo **no existe en la fase 1**. Terraform lo crea cuando `enable_db_node = true`. Cuando existe, ejecuta **PostgreSQL 17** con tres bases (`management`, `stuvcommerce`, `stuvgraph`) y **Uptime Kuma**. Solo acepta 5432 desde el nodo APP.

Para migrar desde la fase 1 sigue primero `docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`.

| Archivo | Destino |
|---|---|
| `docker-compose.yml` | `/opt/stuvvion/docker-compose.yml` |
| `.env.example` | `/opt/stuvvion/.env` (`chmod 600`) |
| `init/01-roles-and-databases.sh` | `/opt/stuvvion/init/` (solo se ejecuta al crear el volumen vacío) |
| `scripts/restore-db.sh` | `/opt/stuvvion/scripts/` |

## Pasos (instalación limpia, sin datos)

1. Entra por SSM (`aws ssm start-session --target <db-instance-id> --region us-east-1`).
2. Crea carpetas y copia archivos: `sudo mkdir -p /opt/stuvvion/{init,scripts,data/pg,data/uptime-kuma}` y `sudo chown -R ubuntu:ubuntu /opt/stuvvion`.
3. Crea `.env` con las mismas contraseñas de base de datos que el APP. `DB_PRIVATE_IP=10.10.2.10`.
4. `cd /opt/stuvvion && docker compose up -d postgres && docker compose ps`.
5. `docker compose exec postgres psql -U postgres -c '\l'` debe listar las tres bases.
6. Respaldo y restauración: `comun/README-comun.md`.
7. `docker compose up -d uptime-kuma`. Acceso por SSM con port forwarding a `localhost:3001`.

## Verificación

```bash
docker compose exec postgres pg_isready -U postgres     # accepting connections
ss -ltn | grep 5432                                     # escucha solo en 10.10.2.10
docker stats --no-stream                                # postgres dentro de 1280 MB
```

## Notas

- Si cambias una contraseña de rol, cámbiala también en el `.env` del APP. PostgreSQL solo lee `init/` en el primer arranque.
- `shared_buffers=512MB`. Si la RAM del nodo supera 85 % sostenido, sigue la matriz de auditoría.
- Estado: escrito, no ejecutado.
