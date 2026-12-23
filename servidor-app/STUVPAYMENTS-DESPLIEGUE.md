# Despliegue de stuvpayments-api (STUVVION PAYMENTS)

Dominio: `pay.stuvvion.com`. Sirve la página de pago (`/p/…`), los avisos de Nuvei (`/webhooks/nuvei/…`) y la API (`/api/v1/…`).
Se hace una sola vez, en este orden. Las versiones siguientes solo necesitan el paso 6.

## 1. DNS
En IONOS, registro A `pay` → IP del servidor. Espera a que `dig +short pay.stuvvion.com` la devuelva.

## 2. Mac: repositorio de imágenes y archivos
`stuvpayments-api` ya está en `infra-terraform/variables.tf`. Si tu `terraform.tfvars` define su propia lista de repositorios, añádelo también ahí.
```bash
cd stuvvion-infra && git checkout main && git pull
cd infra-terraform && terraform plan   # debe crear solo el repositorio stuvpayments-api
terraform apply && cd ..
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1
git clone https://github.com/stuvvion-corp/stuvpayments-api ../stuvpayments-api
```

## 3. Servidor: secretos y configuración
Entra al servidor (`docs/DESPLIEGUE_MANUAL.md`, sección 5). **Antes de copiar los archivos nuevos**: si usas `config.env`, `render-env.sh` falla para todos los servicios cuando falta un secreto de `secrets.list`.

Genera tres valores, cada uno con `openssl rand -hex 32` (contraseñas) u `openssl rand -base64 32` (clave de cifrado):

| Nombre | Cómo |
|---|---|
| `STUVPAY_DB_APP_PASSWORD` | `openssl rand -hex 32` |
| `STUVPAY_DB_MIGRATOR_PASSWORD` | `openssl rand -hex 32` |
| `STUVPAY_CREDENTIALS_KEY` | `openssl rand -base64 32` |

- Con `config.env`: guárdalos en SSM como `/stuvvion/prod/<NOMBRE>` (`docs/SECRETS_SSM.md`).
- Sin `config.env`: añádelos a `.env`.

**Guarda una copia de `STUVPAY_CREDENTIALS_KEY` fuera del servidor.** Si se pierde, cada cliente tiene que volver a introducir sus códigos de Nuvei.

Añade a `config.env` (o a `.env`):
```
STUVPAY_TAG=0.0.0
STUVPAY_PUBLIC_URL=https://pay.stuvvion.com
STUVPAY_CORS_ALLOWED_ORIGINS=https://manager.stuvvion.com
```
Para vender tokens de IA, añade también `STUVPAY_AI_SELLER_ORG_ID` (la organización de STUVVION, con su cuenta de Nuvei configurada) y `STUVPAY_AI_PACKAGES`, con el formato `tokens:centavos,tokens:centavos` y precios con IVA incluido. Sin la organización, la IA no se vende. El gasto se suma al de StuvGraph: revisa `bedrock_monthly_budget_usd` en Terraform, que solo avisa.

Paquetes definidos: `STUVPAY_AI_PACKAGES=250000:1150,750000:2875,2000000:5750`. El menor cuesta $11,50 porque Nuvei cobra $0,10 más IVA fijos por pago, que pesan más en ventas pequeñas.

| Paquete | Precio con IVA | Banco y Nuvei (crédito) | Queda sin IVA |
|---|---|---|---|
| 250.000 tokens | $11,50 | $0,84 | $9,27 |
| 750.000 tokens | $28,75 | $1,94 | $23,31 |
| 2.000.000 tokens | $57,50 | $3,76 | $46,73 |

Calculado con la calculadora referencial de Nuvei (banco 4,62 % con IVA; Nuvei 1,50 % + $0,10, más IVA) y contando el IVA de las comisiones como crédito tributario. De lo que queda, el modelo Nova Micro gasta como máximo $0,28 en el paquete mayor. **Si cambias a un modelo más caro, recalcula los precios.**

Para facturar cada pago, publica antes la versión de Management que incluye `POST /api/v1/service/organization-tokens`, crea en ella la cuenta de servicio `stuvvion-stuvpayments` con el permiso `organization-tokens:issue` (`docs/SERVICE_ACCOUNTS.md` de Management) y guarda su secreto en `STUVPAY_MANAGEMENT_CLIENT_SECRET`. Si aún no vas a facturar, deja `STUVPAY_MANAGEMENT_CLIENT_SECRET=` vacío en `config.env`: lo demás funciona igual, pero sin esa línea `render-env.sh` falla para todos los servicios. **Ese secreto permite actuar en Facturación en nombre de cualquier organización**: guárdalo como una contraseña y rótalo cada 90 días. Después, cada cliente con Facturación contratada elige su punto de emisión en la app, en "Facturas".

Los correos usan `RESEND_API_KEY` y `ADMIN_MAIL_FROM`, los mismos de Management. Hacen falta para producción: Nuvei exige confirmar cada pago por correo a quien pagó.

Y agrega `stuvpayments` a `BACKUP_DATABASES`: sin eso, la base no se respalda.

## 4. Servidor: base de datos
Usa las dos contraseñas del paso 3.
```bash
cd /opt/stuvvion
read -rsp "app: " A; echo; read -rsp "migrator: " M; echo
docker compose exec -T postgres psql -U postgres -v ON_ERROR_STOP=1 -v a="$A" -v m="$M" <<'SQL'
CREATE ROLE stuvpayments_migrator LOGIN PASSWORD :'m';
CREATE ROLE stuvpayments_app LOGIN PASSWORD :'a';
CREATE DATABASE stuvpayments OWNER stuvpayments_migrator;
REVOKE ALL ON DATABASE stuvpayments FROM PUBLIC;
GRANT CONNECT ON DATABASE stuvpayments TO stuvpayments_app;
\connect stuvpayments
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuvpayments_migrator;
ALTER ROLE stuvpayments_app SET statement_timeout = '10s';
ALTER ROLE stuvpayments_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE stuvpayments_app SET lock_timeout = '5s';
SQL
unset A M
```

## 5. Servidor: archivos y certificado
```bash
cp docker-compose.yml docker-compose.yml.bak; cp config/nginx.conf config/nginx.conf.bak
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env' --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf && chmod 750 scripts/*.sh
./scripts/render-env.sh
docker compose exec nginx nginx -t
sudo bash scripts/issue-cert.sh stuvvion.com <correo>   # detiene Nginx unos segundos; incluye pay.stuvvion.com
docker compose restart nginx
```
Compara antes los `.bak` con lo nuevo, por si el servidor tenía cambios que no están en el repositorio.

## 6. Mac: publicar
```bash
ops/release.sh stuvpayments-api 1.0.0
```
Tras el primer arranque sano, `deploy.sh` añade el perfil `stuvpayments` a `COMPOSE_PROFILES`.

## 7. Comprobar
```bash
curl -s -o /dev/null -w "%{http_code}\n" https://pay.stuvvion.com/api/v1/obligations   # 401
curl -s -o /dev/null -w "%{http_code}\n" https://pay.stuvvion.com/p/no-existe          # 404
```
Después, un cobro completo con una cuenta de Nuvei en `TEST` antes de poner ninguna en `LIVE`. El `callbackUrl` que devuelve `PUT /api/v1/nuvei-account` es la dirección de avisos que hay que registrar en Nuvei.

Para volver atrás: `ops/release.sh stuvpayments-api <version-anterior> --solo-desplegar`.
