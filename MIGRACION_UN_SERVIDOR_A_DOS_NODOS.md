# Migración: de un servidor a dos nodos (APP + DB)

Estado de partida: **un servidor** (`enable_db_node = false`, `app_instance_type = t4g.large`, `COMPOSE_PROFILES=single-node`, `DB_HOST=postgres`). PostgreSQL y Uptime Kuma corren en el mismo servidor que las apps.

Estado final: **dos servidores** (`enable_db_node = true`, `app_instance_type = t4g.medium`, `COMPOSE_PROFILES=` vacío, `DB_HOST=<db_private_ip>`). PostgreSQL y Uptime Kuma corren en el nodo DB.

> **Nunca** pongas `enable_db_node = false` cuando el nodo DB ya tiene datos. El nodo DB tiene `prevent_destroy`, así que Terraform se niega a destruirlo; aun así, cualquier cambio de este tipo debe hacerse con respaldo previo.

Costo con Savings Plan EC2 3 años sin pago inicial: un servidor ≈ **$32.72/mes**; dos servidores ≈ **$42.78/mes** (el APP mantiene 80 GB de disco). El compromiso de $0.0290 USD/h cubre la familia t4g: en fase 2 se usa entero, porque dos t4g.medium consumen lo mismo que un t4g.large.

## Antes de empezar

1. Ventana de mantenimiento acordada. Tiempo estimado de corte: 30 a 60 minutos.
2. Respaldo completo: en el servidor único, `sudo -u ubuntu /opt/stuvvion/scripts/backup-db.sh` y verifica que los tres archivos `.sql.gz` aparecen en `s3://<bucket>/db/db/`.
3. Anota las IP y `.env` actuales. Guarda una copia del `.env` fuera del servidor, cifrada.

## Paso 1 · Detener escrituras

En el servidor único (las apps dejan de escribir; Nginx responderá 502 durante el corte):

```bash
cd /opt/stuvvion
docker compose stop management-api commerce-api cms cms-queue
```

## Paso 2 · Respaldo final

```bash
sudo -u ubuntu /opt/stuvvion/scripts/backup-db.sh
```

Registra la fecha y hora de los tres archivos generados.

## Paso 3 · Crear el nodo DB con Terraform

En `terraform.tfvars` (o `variables.tf`):

```hcl
enable_db_node  = true
app_instance_type = "t4g.medium"   # reduce el APP a 4 GB: apps + Redis = ~2.4 GB
```

```bash
terraform plan -out tf.plan     # revisa: crear aws_instance.db, aws_eip.db, asociación; cambiar tipo de app
terraform apply tf.plan
terraform output db_private_ip  # debe ser 10.10.2.10
```

Cambiar `app_instance_type` reinicia el servidor APP (≈ 2 min). Es el corte principal.

## Paso 4 · Preparar el nodo DB

1. Entra por SSM al nodo DB. Verifica el bootstrap (`comun/README-comun.md`).
2. Copia la carpeta `servidor-db/` a `/opt/stuvvion/` (docker-compose.yml, init/, scripts/).
3. Crea `/opt/stuvvion/.env` desde `servidor-db/.env.example` usando **las mismas contraseñas** que hoy están en el `.env` del servidor único. `DB_PRIVATE_IP=10.10.2.10`.
4. Levanta PostgreSQL. El script de `init/` crea roles y bases **solo si el volumen está vacío**:
   ```bash
   cd /opt/stuvvion && docker compose up -d postgres
   docker compose exec postgres psql -U postgres -c '\l'   # deben aparecer management, stuvcommerce, stuvgraph
   ```

## Paso 5 · Restaurar los datos

Los respaldos se hicieron con `--no-owner`, así que los objetos quedan a nombre de `postgres`. Después de restaurar hay que devolverlos a los roles de la aplicación.

```bash
# Desde el nodo DB, por cada base (ejemplo con management):
aws s3 cp s3://<bucket>/db/db/management-<fecha>.sql.gz /tmp/management.sql.gz --region us-east-1
gunzip -c /tmp/management.sql.gz | docker compose exec -T postgres psql -U postgres -d management -v ON_ERROR_STOP=1
docker compose exec -T postgres psql -U postgres -d management -c "REASSIGN OWNED BY postgres TO management_migrator;"
rm -f /tmp/management.sql.gz
```

Repite con `stuvcommerce` (dueño `stuvcommerce_migrator`) y `stuvgraph` (dueño `stuvgraph_app`).

Verificación de datos: compara conteos de filas de tablas clave entre el servidor único y el nodo DB (`SELECT count(*) FROM <tabla>;`). No sigas si no coinciden.

## Paso 6 · Apuntar las apps al nodo DB

En el **servidor APP** (`/opt/stuvvion/.env`):

```bash
COMPOSE_PROFILES=            # vacío: ya no levanta postgres ni kuma
DB_HOST=10.10.2.10
```

Detén los servicios locales de base de datos (el volumen se conserva para la reversión):

```bash
cd /opt/stuvvion
docker compose stop postgres uptime-kuma
docker compose up -d management-api commerce-api cms cms-queue
```

Uptime Kuma: sus monitores no se migran. Vuelve a crearlos en el nodo DB (acceso por SSM con port forwarding a `localhost:3001`).

## Paso 7 · Verificar

```bash
docker compose ps                                              # todo healthy
curl -fsI https://api.<dominio>/actuator/health/readiness      # 200
curl -fsI https://shop.<dominio>/actuator/health/readiness     # 200
curl -fsI https://cms.<dominio>/up                             # 200
```

Prueba funcional: inicio de sesión en `manager.<dominio>` y una consulta en StuvCommerce y en el CMS.

En el nodo DB, instala el respaldo diario (`comun/install-backup-cron.sh`) y ejecuta una prueba de restauración (`restore-db.sh`).

## Reversión (si algo falla antes de cerrar la ventana)

En el servidor APP:

```bash
COMPOSE_PROFILES=single-node
DB_HOST=postgres
cd /opt/stuvvion && docker compose up -d postgres uptime-kuma management-api commerce-api cms cms-queue
```

Las escrituras hechas en el nodo DB durante la ventana se perderían al volver al servidor único. Por eso la reversión solo es limpia si decides volver antes de reabrir al público.

## Limpieza (después de 14 días estables)

```bash
sudo rm -rf /opt/stuvvion/data/pg    # en el servidor APP: libera el volumen antiguo
```

Antes de borrarlo, confirma que existe un respaldo reciente del nodo DB y una restauración probada.

## Riesgos conocidos

- Este procedimiento **no se ha probado** contra una base real. Ensaya el Paso 5 en una base de prueba antes de la ventana.
- Los dueños de objetos (`REASSIGN OWNED`) dependen de que Flyway reaplique sus `afterMigrate` de grants. Verifica permisos de `management_app` y de los roles de StuvCommerce y CMS después de restaurar.
- Durante el corte, Nginx responde 502 para todos los dominios.
