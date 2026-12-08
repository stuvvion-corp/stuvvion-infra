# comun · Configuración base de los nodos y respaldos

Archivos compartidos por los nodos de la plataforma (fase 1: un nodo; fase 2: APP y DB).

| Archivo | Función | Dónde corre |
|---|---|---|
| `setup-os-swap-logs.sh` | Actualiza el SO, crea swap de 2 GB (`swappiness=10`, `vfs_cache_pressure=50`), instala Docker + Compose + Buildx, rotación de logs de Docker (10 MB × 3), límite de journald (500 MB / 14 d), carpetas en `/opt/stuvvion`. Idempotente. | Todos los nodos |
| `backup-db.sh` | `pg_dump` comprimido de cada base de `BACKUP_DATABASES` → `s3://<bucket>/db/<NODE_NAME>/`. Con `flock`, validación `gzip -t` y limpieza local a 3 días. | En el nodo que tiene PostgreSQL: single (APP) o split (DB) |
| `install-backup-cron.sh` | Instala `/etc/cron.d/stuvvion-backup` (02:00 UTC) y copia `backup-db.sh` a `/opt/stuvvion/scripts/`. | En el nodo que tiene PostgreSQL |

## Cómo se ejecuta

**Automático:** Terraform sube `setup-os-swap-logs.sh` a S3 (`bootstrap/`) y el `user_data` de cada EC2 lo descarga y ejecuta en el primer arranque. Verificación por SSM:

```bash
aws ssm start-session --target <instance-id> --region us-east-1
free -h && swapon --show            # Swap 2.0G
sysctl vm.swappiness vm.vfs_cache_pressure
docker info --format '{{.Architecture}}'   # aarch64
```

**Manual (si el bootstrap falló):** `sudo bash comun/setup-os-swap-logs.sh --docker-user ubuntu`.

## Respaldos (en el nodo que tiene PostgreSQL)

1. En `/opt/stuvvion/.env`: `BACKUP_BUCKET`, `NODE_NAME` (`single` en fase 1; `db` en fase 2) y `BACKUP_DATABASES="management stuvcommerce stuvgraph"`.
2. `sudo bash comun/install-backup-cron.sh`.
3. Prueba inmediata: `sudo -u ubuntu /opt/stuvvion/scripts/backup-db.sh && tail /var/log/stuvvion-backup.log`.
4. **Prueba de restauración** (obligatoria antes de producción): `/opt/stuvvion/scripts/restore-db.sh db/<NODE_NAME>/management-<fecha>.sql.gz`.

La retención en S3 (30 días) la aplica el ciclo de vida creado por Terraform.
