# Despliegue de einvoicing-api (facturación electrónica)

Dominios: `invoice.<dominio>` = API de facturación (integraciones) y `e-invoice.<dominio>` = frontend (con `/api/` hacia la API en el mismo origen, porque la API no admite CORS). El ambiente del SRI
(pruebas = celcer, producción = cel) se elige **por emisor** (`environment` 1 = pruebas, 2 = producción). Empieza siempre en 1.

Requisitos previos fuera de este repo: repo ECR `stuvvion/einvoicing-api`, el repo `stuvvion-corp/einvoicing` en `github_repositories` de Terraform (OIDC) y las variables
`AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID` en GitHub (como en los otros repos).

## 1. Mac: publicar archivos
```
cd stuvvion-infra && git checkout main && git pull
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1
```

## 2. Servidor: base de datos (el script `init/03` no corre en un volumen existente)
```
cd /opt/stuvvion
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env' --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf && chmod 750 scripts/*.sh
read -rs P; docker compose exec -T postgres psql -U postgres -v ON_ERROR_STOP=1 -v p="$P" <<'SQL'
CREATE ROLE einvoicing_app LOGIN PASSWORD :'p';
CREATE DATABASE einvoicing OWNER einvoicing_app;
REVOKE ALL ON DATABASE einvoicing FROM PUBLIC;
GRANT CONNECT ON DATABASE einvoicing TO einvoicing_app;
SQL
unset P
```
Guarda esa misma contraseña en `.env` como `EINVOICING_DB_PASSWORD` (paso 4).

## 3. Management (Manager > plataforma)
Crear la cuenta de servicio `stuvvion-stuvfact` (`appKey=stuvfact`, scopes `entitlements:read usage:write`), plan de StuvFact publicado con
`module.einvoicing=true`, `module.einvoicing_ec=true`, `einvoicing.documents.monthly`, `einvoicing.issuers.max`, y suscribir a la organización de STUVVION (ver `management/docs/EINVOICING_ERP_PLANS.md`). El secreto se muestra una sola vez.

## 4. Servidor: `.env` (modo clásico) — sin pegar valores en chats
```
cp .env .env.bak-$(date +%Y%m%d-%H%M)
echo "EINVOICING_TAG=0.0.0" >> .env
read -rs V; echo "EINVOICING_DB_PASSWORD=$V" >> .env; unset V
echo "EINVOICING_VAULT_MASTER_KEY=$(openssl rand -base64 32)" >> .env
read -rs V; echo "STUVFACT_CLIENT_SECRET=$V" >> .env; unset V
echo "STUVFACT_CLIENT_ID=stuvvion-stuvfact" >> .env
```
Añade `EINVOICING_PROVIDER_RUC`, `EINVOICING_PROVIDER_LEGAL_NAME`, `EINVOICING_PROVIDER_ADDRESS` y `EINVOICING_PROVIDER_EMAIL` con los datos de STUVVION.
**Respalda `EINVOICING_VAULT_MASTER_KEY` fuera del servidor**: sin ella no se abren los certificados guardados.

**Añade `einvoicing` a `BACKUP_DATABASES`** en `/opt/stuvvion/.env` y corre `/opt/stuvvion/scripts/backup-db.sh`: sin eso los comprobantes no se respaldan.

## 5. Desplegar
Sube el tag del repo `einvoicing` (`git tag vX.Y.Z && git push origin vX.Y.Z`). El CI construye, sube a ECR y llama a `deploy.sh einvoicing-api <tag>`, que además añade el perfil `einvoicing` a `COMPOSE_PROFILES` tras el primer arranque sano.
Comprobar: `docker compose ps einvoicing-api` (healthy) y `docker compose logs --since=5m einvoicing-api | grep -iE "error|flyway|started"`.

## 6. Configurar a STUVVION como emisor (ambiente de pruebas)
Con un token de usuario OWNER de la organización STUVVION: `POST /api/v1/issuers` (`taxId`, `legalName`, `matrixAddress`, `environment: 1`), alta de establecimiento y punto de emisión, y `PUT /api/v1/issuers/{id}/certificate` (multipart `p12` + `password`). La carga del certificado es única.

## 7. Facturar los planes de STUVVION (Management emite al cobrar)
Requisitos, en este orden:
1. Pasos 1 a 6 completos: la organización STUVVION suscrita a facturación, con certificado y punto de emisión activos, y una factura de prueba **autorizada**.
2. `RESEND_API_KEY` y `ADMIN_MAIL_FROM` en el `.env` (ya los usa Management): `einvoicing-api` envía el XML y el PDF al cliente.
3. Manager desplegado con el formulario de datos de facturación. Sin él, el cliente no puede pagar cuando la función está encendida.
4. Management desplegado con la migración `V35`, con la función apagada.

Encender en el servidor (los dos valores son UUID, no secretos):
```
cp .env .env.bak-$(date +%Y%m%d-%H%M)
sed -i '/^BILLING_EINVOICING_/d' .env
cat >> .env <<'EOF'
BILLING_EINVOICING_ENABLED=true
BILLING_EINVOICING_ORGANIZATION_ID=<id de la organización STUVVION>
BILLING_EINVOICING_EMISSION_POINT_ID=<id del punto de emisión>
EOF
docker compose up -d management-api
```
Comprobar con un pago de prueba en Nuvei staging: Manager > Facturación pasa a "Factura electrónica enviada a…" y llega el correo. Para apagarla: `BILLING_EINVOICING_ENABLED=false` y repetir `docker compose up -d management-api`.
Si un cobro se reembolsa con la factura ya enviada, hay que anularla en el portal del SRI (detalle en `management/docs/PAYMENTS.md`).

## Pendiente antes de producción real (`environment: 2`)
Prueba completa contra celcer con un `.p12` real, cierre de los puntos ★ de `einvoicing/docs/04_AUDITORIA_TRIBUTARIA.md` y publicar el cliente (`einvoicing-app`) en un host del mismo origen que `/api`.

## Dominios y frontend (invoice / e-invoice)
1. **IONOS (DNS):** registros A `invoice` y `e-invoice` → IP del servidor. Antes de emitir el certificado.
2. **Terraform (Mac):** añade `"stuvvion-corp/einvoicing-app" = "1495519528"` a `github_repositories` en `terraform.tfvars`, y `terraform plan` / `apply` (crea el ECR `einvoicing-web` y amplía el OIDC).
3. **GitHub:** copia `AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID` al repo `einvoicing-app` (mismo comando del paso de variables del backend, con `-R stuvvion-corp/einvoicing-app`).
4. **Servidor:** baja los archivos (paso 2), `echo "EINVOICING_WEB_TAG=0.0.0" >> .env`, añade `https://e-invoice.<dominio>` a `CORS_ALLOWED_ORIGINS` de Management, y emite el certificado ampliado: `sudo bash scripts/issue-cert.sh <dominio> <correo>` (detiene Nginx unos segundos).
5. **Frontend:** tag `vX.Y.Z` en `einvoicing-app` (lo construye y despliega `deploy.yml`).
6. Comprobar: `curl -sI https://e-invoice.<dominio>/healthz` (200 tras el despliegue) y `curl -s -o /dev/null -w "%{http_code}" https://invoice.<dominio>/api/v1/issuers` (debe ser 401, no 502).
