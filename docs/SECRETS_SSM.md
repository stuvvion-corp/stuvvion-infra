# Secretos de infraestructura en AWS SSM Parameter Store

Objetivo: que `/opt/stuvvion` no tenga en disco ningún secreto. Los secretos viven en SSM Parameter Store
(`SecureString`, clave KMS `aws/ssm`) bajo `/stuvvion/prod/<NOMBRE>`; la configuración no sensible vive en
`/opt/stuvvion/config.env`. `scripts/render-env.sh` une ambos en `/run/stuvvion/env` (tmpfs, 0600, desaparece al
apagar) y `/opt/stuvvion/.env` pasa a ser un enlace simbólico a ese archivo, así que `docker compose`,
`deploy.sh`, `backup-db.sh` y `ops/estado.sh` siguen funcionando sin cambios.

Las credenciales de integraciones (Resend, Stripe, etc.) que se gestionan desde Manager > Credenciales siguen
cifradas en la base de datos de Management; este mecanismo cubre lo que el servidor necesita para arrancar.

## Piezas

| Archivo | Dónde corre | Qué hace |
|---|---|---|
| `servidor-app/secrets.list` | servidor | Lista de NOMBRES que viven en SSM (nunca valores). |
| `servidor-app/scripts/render-env.sh` | servidor | `config.env` + SSM → `/run/stuvvion/env`, y enlaza `.env`. Sin `config.env` no hace nada (modo antiguo). |
| `servidor-app/systemd/stuvvion-env.service` | servidor | Ejecuta `render-env.sh` en cada arranque. |
| `servidor-app/scripts/deploy.sh` | servidor | Si existe `config.env`, edita los `*_TAG`/`COMPOSE_PROFILES` ahí y vuelve a renderizar. |
| `servidor-app/scripts/export-secrets-for-ssm.sh` | servidor | Paso 1 de la migración: sube los valores actuales a S3 (SSE) para importarlos. |
| `ops/import-secrets-to-ssm.sh` | Mac | Paso 2: crea los parámetros en SSM y borra todas las versiones del objeto temporal de S3. |

Permisos: el rol de la instancia ya tiene `AmazonSSMManagedInstanceCore` (incluye `ssm:GetParameters`) y la
clave `aws/ssm` permite descifrar a cualquier principal de la cuenta a través de SSM, así que **no hace falta
cambiar IAM ni Terraform**. Mejora opcional posterior: limitar la lectura a `/stuvvion/prod/*` con una política propia.

## Migración (una sola vez)

Antes de empezar: copia de seguridad de la base y del `.env` actual (queda cifrado en S3 solo hasta el paso 7).

### 1. Mac: publicar los archivos nuevos en el bucket de bootstrap

```bash
cd stuvvion-infra && git checkout main && git pull
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1
```

### 2. Servidor (`aws ssm start-session --target i-0d351ee8cdc505bdc --region us-east-1`, luego `sudo -iu ubuntu`)

```bash
cd /opt/stuvvion
for f in secrets.list scripts/render-env.sh scripts/export-secrets-for-ssm.sh scripts/deploy.sh systemd/stuvvion-env.service; do
  aws s3 cp "s3://stuvvion-db-backups-prod/bootstrap/servidor-app/$f" "/opt/stuvvion/$f" --only-show-errors --region us-east-1
done
chmod 750 scripts/*.sh
./scripts/backup-db.sh
cp -p .env "/home/ubuntu/env.antes-de-ssm.$(date +%Y%m%d%H%M)"   # copia local temporal, se destruye en el paso 7
./scripts/export-secrets-for-ssm.sh                              # imprime solo nombres
```

### 3. Mac: importar a SSM

```bash
bash ops/import-secrets-to-ssm.sh
aws ssm get-parameters-by-path --path /stuvvion/prod/ --region us-east-1 --query 'Parameters[].Name' --output text | tr '\t' '\n' | sort
```

Deben aparecer los nombres que imprimió el paso 2 (los que estaban vacíos en `.env` no se crean).

### 4. Servidor: separar configuración y secretos

```bash
cd /opt/stuvvion
sudo cp systemd/stuvvion-env.service /etc/systemd/system/ && sudo systemctl daemon-reload
PATTERN="^($(grep -vE '^\s*(#|$)' secrets.list | sed 's/[[:space:]]//g' | paste -sd'|' -))=.+"
grep -vE "$PATTERN" .env > config.env && chmod 600 config.env
grep -cE "$PATTERN" .env        # cuántas líneas de secreto se quitaron (las vacías se quedan como marcador)
mv .env .env.legacy && chmod 600 .env.legacy
sudo systemctl enable --now stuvvion-env
systemctl status stuvvion-env --no-pager | head -5
ls -l .env                      # debe ser: .env -> /run/stuvvion/env
docker compose config --quiet && echo "compose OK"
```

Si `render-env.sh` falla porque falta un parámetro, añade esa línea vacía a
`config.env` (por ejemplo `NUVEI_SECRET_KEY=`) y repite `sudo systemctl restart stuvvion-env`.

### 5. Comprobar sin reiniciar producción

```bash
cd /opt/stuvvion
diff <(sort .env.legacy) <(sort /run/stuvvion/env) >/dev/null && echo "IDÉNTICO" || echo "DIFERENTE: revisar (no imprimas valores)"
docker compose ps
```

Debe decir `IDÉNTICO`. Los contenedores en marcha no cambian: la variable de entorno ya estaba dentro de ellos.

### 6. Comprobar un reinicio (en una ventana de mantenimiento)

```bash
sudo reboot
# al volver:
systemctl is-active stuvvion-env && ls -l /opt/stuvvion/.env && docker compose -f /opt/stuvvion/docker-compose.yml ps
```

### 7. Borrar las copias en claro

Solo cuando el paso 5 diga `IDÉNTICO` y un despliegue normal (`deploy.sh`) haya funcionado:

```bash
shred -u /opt/stuvvion/.env.legacy /home/ubuntu/env.antes-de-ssm.*
```

## Operación diaria

- **Cambiar un secreto (rotación):** en el Mac
  `aws ssm put-parameter --name /stuvvion/prod/NOMBRE --type SecureString --overwrite --value file:///ruta/temporal --region us-east-1`,
  borra el archivo temporal y en el servidor `./scripts/render-env.sh && docker compose up -d <servicio>`.
  Cada cambio deja versión en SSM y registro en CloudTrail.
- **Añadir un secreto nuevo:** créalo en SSM, añade el nombre a `secrets.list`, súbelo con el `aws s3 sync` y
  vuelve a renderizar. Si se añade una línea en `.env.example`, déjala vacía y documenta que va en SSM.
- **Despliegues:** sin cambios, `deploy.sh <servicio> <tag>` edita `config.env` y vuelve a renderizar.
- **Nunca** escribas un valor de `secrets.list` en `config.env`: `render-env.sh` avisa si lo encuentra.

## Volver atrás

```bash
cd /opt/stuvvion
sudo systemctl disable --now stuvvion-env
cp --remove-destination /run/stuvvion/env .env   # .env vuelve a ser un archivo normal con todo
chmod 600 .env && mv config.env config.env.off
```

Sin `config.env`, `deploy.sh` y `render-env.sh` vuelven al modo antiguo.
