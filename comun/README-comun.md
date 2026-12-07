# comun · Configuración base de los nodos y respaldos

Archivos compartidos por los 3 servidores.

| Archivo | Función | Dónde corre |
|---|---|---|
| `setup-os-swap-logs.sh` | Actualiza el SO, crea swap de 2 GB (`swappiness=10`, `vfs_cache_pressure=50`), instala Docker + Compose + Buildx, rotación de logs de Docker (10 MB × 3), límite de journald (500 MB / 14 d), carpetas en `/opt/stuvvion`. Idempotente. | Los 3 nodos |
| `backup-db.sh` | `pg_dump` comprimido de cada base listada en `BACKUP_DATABASES` → `s3://<bucket>/db/<nodo>/`. Con `flock`, validación `gzip -t` y limpieza local a 3 días. | Nodos 1 y 2 |
| `install-backup-cron.sh` | Instala `/etc/cron.d/stuvvion-backup` (02:00 UTC) y copia `backup-db.sh` a `/opt/stuvvion/scripts/`. | Nodos 1 y 2 |

## Cómo se ejecuta

**Automático:** Terraform sube `setup-os-swap-logs.sh` a S3 (`bootstrap/`) y el `user_data` de cada EC2 lo descarga y ejecuta en el primer arranque. Verificación por SSM:

```bash
aws ssm start-session --target <instance-id> --region <region>
free -h && swapon --show            # Swap 2.0G
sysctl vm.swappiness vm.vfs_cache_pressure
docker info --format '{{.Architecture}}'   # aarch64
cat /etc/docker/daemon.json
```

**Manual (si el bootstrap falló):** `sudo bash comun/setup-os-swap-logs.sh --docker-user ubuntu`.

## Respaldos (nodos 1 y 2)

1. En `/opt/stuvvion/.env`: `BACKUP_BUCKET`, `NODE_NAME` (`node1`/`node2`), `BACKUP_DATABASES` (`management` en nodo 1; `stuvcommerce stuvgraph` en nodo 2).
2. `sudo bash comun/install-backup-cron.sh`.
3. Prueba inmediata: `sudo -u ubuntu /opt/stuvvion/scripts/backup-db.sh && tail /var/log/stuvvion-backup.log`.
4. **Prueba de restauración** (obligatoria antes de producción): `servidor1-core/scripts/restore-db.sh db/node1/management-<fecha>.sql.gz`.

La retención en S3 (30 días) la aplica el ciclo de vida creado por Terraform.
