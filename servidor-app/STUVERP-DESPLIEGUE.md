# Despliegue de StuvERP (API y web)

Un dominio, `erp.stuvvion.com`: la web en `/` y la API en `/api/`, en el mismo origen. La persona inicia sesión contra Management (`api.stuvvion.com`).
El ERP usa la base `stuverp` del mismo PostgreSQL y no necesita Redis.

> Solo entra quien tiene el ERP contratado (paso 4b). Fusiona antes el PR 46 de `stuverp`, que añade ese control: **no publiques una versión anterior**.

Se hace una vez, en este orden. Las versiones siguientes solo necesitan el paso 5.

## 1. DNS
En IONOS, registro A `erp` → IP del servidor. Sin él no se emite el certificado.

## 2. Mac: repositorio de imágenes
```bash
cd stuvvion-infra && git checkout main && git pull
cd infra-terraform && terraform plan   # debe crear el repositorio stuverp-web (y ampliar el permiso de despliegue)
terraform apply && cd ..
git clone https://github.com/stuvvion-corp/stuverp ../stuverp
git clone https://github.com/stuvvion-corp/stuverp-app ../stuverp-app
```
Publicando con `ops/release.sh` no hace falta nada en GitHub. Para publicar con tags (`release.yml` / `deploy.yml`) habría que añadir
`stuverp` y `stuverp-app` a `github_repositories` en `terraform.tfvars` y crear en ambos las variables `AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID`.

## 3. Servidor: secretos y configuración
**Antes de copiar los archivos nuevos**: si usas `config.env`, `render-env.sh` falla para todos los servicios cuando falta un secreto de `secrets.list`.

| Nombre | Cómo |
|---|---|
| `ERP_DB_PASSWORD` | `openssl rand -hex 32` |
| `ERP_ENCRYPTION_KEY` | `openssl rand -base64 32` (guarda una copia fuera del servidor) |
| `ERP_HR_ENCRYPTION_KEY` | `openssl rand -base64 32` (guarda una copia: cifra los datos bancarios) |
| `ERP_MANAGEMENT_CLIENT_SECRET` | el secreto de la cuenta de servicio del paso 4b |

Los cuatro van en SSM (`/stuvvion/prod/<NOMBRE>`) si usas `config.env`, o en `.env` si no.

Añade a `config.env` (o `.env`):
```
ERP_TAG=0.0.0
ERP_WEB_TAG=0.0.0
ERP_CORS_ALLOWED_ORIGINS=https://erp.stuvvion.com
```
Y en la línea `CORS_ALLOWED_ORIGINS` de Management, añade `,https://erp.stuvvion.com` (sin esto no se puede iniciar sesión).
Agrega `stuverp` a `BACKUP_DATABASES`.

## 4. Servidor: base de datos
```bash
cd /opt/stuvvion
read -rsp "ERP_DB_PASSWORD: " P; echo
docker compose exec -T postgres psql -U postgres -v ON_ERROR_STOP=1 -v p="$P" <<'SQL'
CREATE ROLE erp_tenant NOLOGIN;
CREATE ROLE stuverp_app LOGIN PASSWORD :'p';
GRANT erp_tenant TO stuverp_app WITH ADMIN OPTION;
CREATE DATABASE stuverp OWNER stuverp_app;
REVOKE ALL ON DATABASE stuverp FROM PUBLIC;
GRANT CONNECT ON DATABASE stuverp TO stuverp_app;
\connect stuverp
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuverp_app;
GRANT USAGE ON SCHEMA public TO erp_tenant;
SQL
unset P
```
La API crea sus tablas al arrancar. `erp_tenant` es el rol con seguridad por fila: cada petición solo ve su organización.

Después copia los archivos nuevos, emite el certificado (incluye `erp`) y recarga Nginx: `LEVANTAR-TODO.md`, paso 5.

## 4b. Management: cuenta de servicio y plan
1. Crea la cuenta de servicio `stuvvion-stuverp` con `appKey=stuverp` y los permisos `entitlements:read usage:write` (`docs/SERVICE_ACCOUNTS.md` de Management). El secreto se muestra una sola vez: es `ERP_MANAGEMENT_CLIENT_SECRET`.
2. Crea y publica un plan de `stuverp` con `module.erp=true`, `erp.companies.max` y `erp.users.max`.
3. Suscribe a ese plan a las organizaciones que lo contraten, incluida la tuya para probar.

Sin el secreto la API responde `503`; sin suscripción, `402` ("Producto no contratado"). Con la suscripción suspendida o cancelada solo permite consultar.

## 5. Mac: publicar
Por etiqueta, con la función `release` de `LEVANTAR-TODO.md` (paso 8; antes, las variables de GitHub del paso 2):
```bash
release stuverp v1.0.1
release stuverp-app v1.0.0
```
Sin Actions también sirve `ops/release.sh stuverp-api 1.0.1` y `ops/release.sh stuverp-web 1.0.0`.

## 6. Comprobar
```bash
curl -s -o /dev/null -w "%{http_code}\n" https://erp.stuvvion.com/              # 200
curl -s -o /dev/null -w "%{http_code}\n" https://erp.stuvvion.com/api/v1/hr/me/access   # 401
```
Luego inicia sesión en `https://erp.stuvvion.com`. La carga de documentos de RR. HH. no está disponible todavía (no hay bucket ni permiso IAM).

Para volver atrás: `ops/release.sh stuverp-api <version-anterior> --solo-desplegar`.
