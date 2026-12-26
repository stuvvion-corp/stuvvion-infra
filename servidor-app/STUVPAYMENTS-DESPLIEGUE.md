# Despliegue de stuvpayments-api (STUVVION PAYMENTS)

Dos dominios, el mismo contenedor:

- `pay.stuvvion.com`: lo que ve quien paga. Página de pago (`/p/…`), QR de cobro (`/q/…`) y avisos de Nuvei (`/webhooks/nuvei/…`). `STUVPAY_PUBLIC_URL` apunta aquí.
- `payments.stuvvion.com`: la API (`/api/v1/…`) que usa la app de escritorio. Los instaladores se crean con `-Pstuvvion.env=prod -Pstuvvion.prod.apiBaseUrl=https://payments.stuvvion.com -Pstuvvion.prod.authBaseUrl=https://api.stuvvion.com`.
Se hace una sola vez, en este orden. Las versiones siguientes solo necesitan el paso 6.

## 1. DNS
En IONOS, registros A `pay` y `payments` → IP del servidor. Espera a que `dig +short` devuelva esa IP para los dos; sin ambos el certificado no se emite.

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

**Socios (marca blanca).** `STUVPAY_PARTNER_ORG_IDS=` con los identificadores de las organizaciones socias, separados por comas; vacío, nadie es socio.

**IA.** Se contrata en Manager: cada organización usa hasta el límite de tokens de su plan de `stuvpayments`. No se configura nada más en este archivo; necesita la cuenta de servicio del párrafo siguiente.

1. Publica antes la versión de Management con la migración V38 (registra la aplicación `stuvpayments` y la medida `ai.tokens`).
2. En Manager, crea los planes de `stuvpayments` con `ai.tokens.monthly` (tokens al mes) y suscribe a las organizaciones. Solo cuentan las suscripciones activas o de prueba.

Para fijar precios: con el modelo Nova Micro, un millón de tokens cuesta como máximo unos $0,14. Si cambias de modelo, recalcula. El gasto se suma al de StuvGraph: revisa `bedrock_monthly_budget_usd` en Terraform, que solo avisa.

**Cuenta de servicio (facturas e IA).** En Management, crea `stuvvion-stuvpayments` con `appKey=stuvpayments` y los permisos `organization-tokens:issue entitlements:read usage:write` (`docs/SERVICE_ACCOUNTS.md` de Management) y guarda su secreto en `STUVPAY_MANAGEMENT_CLIENT_SECRET`. Si aún no vas a facturar ni ofrecer IA, deja `STUVPAY_MANAGEMENT_CLIENT_SECRET=` vacío en `config.env`: lo demás funciona igual, pero sin esa línea `render-env.sh` falla para todos los servicios. **Ese secreto permite actuar en Facturación en nombre de cualquier organización**: guárdalo como una contraseña y rótalo cada 90 días. Después, cada cliente con Facturación contratada elige su punto de emisión en la app, en "Facturas".

Los correos usan `RESEND_API_KEY` y `ADMIN_MAIL_FROM`, los mismos de Management. Hacen falta para producción: Nuvei exige confirmar cada pago por correo a quien pagó.

Y agrega `stuvpayments` a `BACKUP_DATABASES`: sin eso, la base no se respalda.

Para recibir por correo los errores internos del servicio, pon tu dirección en `STUVPAY_OPERATIONS_EMAIL`.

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
sudo bash scripts/issue-cert.sh stuvvion.com <correo>   # detiene Nginx unos segundos; incluye pay y payments
docker compose restart nginx
```
Compara antes los `.bak` con lo nuevo, por si el servidor tenía cambios que no están en el repositorio.

## 6. Mac: publicar
Por etiqueta, con la función `release` de `LEVANTAR-TODO.md` (pasos 2 y 8):
```bash
release stuvpayments-api v1.0.0
```
Sin Actions también sirve `ops/release.sh stuvpayments-api 1.0.0`.
Tras el primer arranque sano, `deploy.sh` añade el perfil `stuvpayments` a `COMPOSE_PROFILES`.

## 7. Comprobar
```bash
curl -s -o /dev/null -w "%{http_code}\n" https://payments.stuvvion.com/api/v1/obligations   # 401
curl -s -o /dev/null -w "%{http_code}\n" https://pay.stuvvion.com/p/no-existe          # 404
```
Después, un cobro completo con una cuenta de Nuvei en `TEST` antes de poner ninguna en `LIVE`. El `callbackUrl` que devuelve `PUT /api/v1/nuvei-account` es la dirección de avisos que hay que registrar en Nuvei.

Para volver atrás: `ops/release.sh stuvpayments-api <version-anterior> --solo-desplegar`.

## Monitor externo y alarmas

Cuando el servicio ya responda, en `infra-terraform/terraform.tfvars`:

```
monitored_hosts        = { payments = "pay.stuvvion.com" }
monitoring_alert_email = "tu-correo"
```

`terraform plan` debe mostrar solo el chequeo de Route 53, la alarma, el tema SNS y la suscripción. Tras `apply`, confirma el correo que envía AWS: sin eso no llega ninguna alarma. Para probarlo, detén el contenedor unos minutos. Avisa cuando el servicio deja de responder `UP` desde fuera y cuando se recupera. Su costo está en la [tarifa de Route 53](https://aws.amazon.com/route53/pricing/) (chequeo HTTPS con búsqueda de texto) más la alarma de CloudWatch.

## App web (cobros.stuvvion.com)

Es la misma app de escritorio y móvil, en el navegador. Va en su propio dominio y contenedor (`stuvpayments-web`), aparte de la API. Primero tienen que estar publicados la API (con CORS para la web) y los pasos anteriores.

1. **DNS.** En IONOS, registro A `cobros` → IP del servidor. Sin él no se puede ampliar el certificado, y falla la emisión para todos los dominios.
2. **Mac.** `cd infra-terraform && terraform apply` crea el repositorio `stuvpayments-web`. Si tu `terraform.tfvars` define su propia lista de repositorios, añádelo ahí. Sube los archivos a `bootstrap/servidor-app/` como en el paso 2.
3. **Servidor.** En `config.env` (o `.env`):
   - `STUVPAY_WEB_TAG=0.0.0`
   - `STUVPAY_CORS_ALLOWED_ORIGINS=https://manager.stuvvion.com,https://cobros.stuvvion.com`
   - agrega `https://cobros.stuvvion.com` a `CORS_ALLOWED_ORIGINS` (Management, para iniciar sesión).

   Copia los archivos y amplía el certificado como en el paso 5. Luego `docker compose up -d management-api stuvpayments-api` para que tomen los orígenes nuevos.
4. **Publicar.** `ops/release.sh stuvpayments-web X.Y.Z` desde el Mac, o una etiqueta `vX.Y.Z` en `stuvpayments-app` (GitHub Actions necesita el repositorio en `github_repositories` de Terraform y las variables `AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID`).
5. **Comprobar.** `curl -fsS https://cobros.stuvvion.com/healthz` responde `ok`. Entra con tu usuario y abre Inicio.

La sesión dura lo que la pestaña, no hay huella y hace falta un navegador reciente (Chrome o Edge 119, Firefox 120, Safari 18.2).
