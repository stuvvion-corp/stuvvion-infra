# Levantar todo en el servidor y retirar el CMS Laravel

Publicación con **etiquetas y GitHub Actions** (repositorios públicos). Ya funcionan Management, Manager, StuvCommerce (API), Facturación y StuvGraph.
Este recorrido publica los cobros con Nuvei (management `v1.0.25`, manager `v1.0.35`), levanta StuvPayments y StuvERP y retira el CMS Laravel.
Sigue el orden; si un paso falla, no sigas. Fusiona antes el PR de `release.yml` en `stuvpayments-api`.

## 1. IONOS y Manager
- En IONOS, registros A `pay`, `payments` y `erp` → IP del servidor. `dig +short erp.stuvvion.com` (y los otros) debe devolverla.
- En Manager → **Cuentas de servicio**, crea (el secreto se muestra una sola vez):
  - `stuvvion-stuverp`, app `stuverp`, permisos `entitlements:read usage:write`.
  - `stuvvion-stuvpayments`, app `stuvpayments`, permisos `organization-tokens:issue entitlements:read usage:write` (solo si ya vas a facturar u ofrecer IA en Payments).
- En Manager, crea y publica un plan de `stuverp` con `module.erp=true`, `erp.companies.max` y `erp.users.max`, y suscribe tu organización.

## 2. Mac: Terraform, variables de GitHub y archivos
```bash
cd stuvvion-infra && git checkout main && git pull
cd infra-terraform
for r in stuverp stuverp-app stuvpayments-api; do
  grep -q "\"stuvvion-corp/$r\"" terraform.tfvars || R=$r ID=$(gh api repos/stuvvion-corp/$r --jq .id) \
    perl -i -pe 's/^(\s*github_repositories\s*=\s*\{.*)$/$1\n  "stuvvion-corp\/$ENV{R}" = "$ENV{ID}"/' terraform.tfvars
done
grep -A20 github_repositories terraform.tfvars
terraform plan
terraform apply
ROLE=$(terraform output -raw github_deploy_role_arn); NODE=$(terraform output -raw app_instance_id)
for r in stuverp stuverp-app stuvpayments-api; do
  gh variable set AWS_DEPLOY_ROLE_ARN -R stuvvion-corp/$r -b "$ROLE"
  gh variable set APP_INSTANCE_ID    -R stuvvion-corp/$r -b "$NODE"
done
cd ..
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1
```

En `grep` deben verse los tres repositorios. `terraform plan` crea `stuverp-web` (y los que falten) y actualiza el rol de despliegue: **no debe destruir nada**; si destruye algo, no apliques.

## 3. Secretos
Mira en el servidor cuál es tu caso: `ls /opt/stuvvion/config.env`.

### 3a. Si `config.env` existe: en el Mac (van a SSM)
No reemplaza un secreto que ya exista.
```bash
put() { aws ssm put-parameter --region us-east-1 --type SecureString --name /stuvvion/prod/$1 --value "$2" >/dev/null && echo "ok $1"; }
for n in STUVPAY_DB_APP_PASSWORD STUVPAY_DB_MIGRATOR_PASSWORD ERP_DB_PASSWORD; do put $n "$(openssl rand -hex 32)"; done
for n in STUVPAY_CREDENTIALS_KEY ERP_ENCRYPTION_KEY ERP_HR_ENCRYPTION_KEY; do put $n "$(openssl rand -base64 32)"; done
printf 'Secreto de stuvvion-stuverp: '; read -rs S; echo; put ERP_MANAGEMENT_CLIENT_SECRET "$S"
printf 'Secreto de stuvvion-stuvpayments (Enter si aún no): '; read -rs S; echo; [ -n "$S" ] && put STUVPAY_MANAGEMENT_CLIENT_SECRET "$S"; unset S
```

### 3b. Si no existe `config.env`: en el servidor (van a `.env`)
No muestra ningún valor. Guarda después una copia de las claves de cifrado fuera del servidor.
```bash
cd /opt/stuvvion && cp .env .env.antes-secretos; [ -n "$(tail -c1 .env)" ] && echo >> .env
add() { grep -q "^$1=" .env || echo "$1=$2" >> .env; }
for n in STUVPAY_DB_APP_PASSWORD STUVPAY_DB_MIGRATOR_PASSWORD ERP_DB_PASSWORD; do add $n "$(openssl rand -hex 32)"; done
for n in STUVPAY_CREDENTIALS_KEY ERP_ENCRYPTION_KEY ERP_HR_ENCRYPTION_KEY; do add $n "$(openssl rand -base64 32)"; done
read -rsp "Secreto de stuvvion-stuverp: " S; echo; add ERP_MANAGEMENT_CLIENT_SECRET "$S"
read -rsp "Secreto de stuvvion-stuvpayments (Enter si aún no): " S; echo; add STUVPAY_MANAGEMENT_CLIENT_SECRET "$S"; unset S
```

## 4. Servidor: archivos nuevos y variables
```bash
cd /opt/stuvvion
cp docker-compose.yml docker-compose.yml.antes; cp config/nginx.conf config/nginx.conf.antes
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env' --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf && chmod 750 scripts/*.sh
diff docker-compose.yml.antes docker-compose.yml; diff config/nginx.conf.antes config/nginx.conf   # revisa que no se pierda un cambio tuyo

F=.env; [ -f config.env ] && F=config.env; cp $F $F.antes; [ -n "$(tail -c1 $F)" ] && echo >> $F
add() { grep -q "^$1=" $F || echo "$1=$2" >> $F; }
add STUVPAY_TAG 0.0.0
add STUVPAY_PUBLIC_URL https://pay.stuvvion.com
add STUVPAY_CORS_ALLOWED_ORIGINS https://manager.stuvvion.com
add STUVPAY_MANAGEMENT_CLIENT_SECRET ""
add ERP_TAG 0.0.0
add ERP_WEB_TAG 0.0.0
add ERP_CORS_ALLOWED_ORIGINS https://erp.stuvvion.com
grep -q '^CORS_ALLOWED_ORIGINS=.*erp\.stuvvion' $F || sed -i '/^CORS_ALLOWED_ORIGINS=/s#\(["'"'"']\?\)$#,https://erp.stuvvion.com\1#' $F
grep -q '^BACKUP_DATABASES=.*stuverp' $F || sed -i 's/^\(BACKUP_DATABASES="[^"]*\)"/\1 stuvpayments stuverp"/' $F
grep -E '^(CORS_ALLOWED_ORIGINS|BACKUP_DATABASES)=' $F   # revisa las dos líneas

if [ -f config.env ]; then ./scripts/render-env.sh; fi
docker compose config -q && echo CONFIG-OK
```

## 5. Servidor: bases de datos
```bash
cd /opt/stuvvion
val() { grep "^$1=" .env | tail -1 | cut -d= -f2- | tr -d "\"'"; }
A=$(val STUVPAY_DB_APP_PASSWORD); M=$(val STUVPAY_DB_MIGRATOR_PASSWORD); E=$(val ERP_DB_PASSWORD)
[ -n "$A" ] && [ -n "$M" ] && [ -n "$E" ] || echo "ALTO: faltan secretos"
docker compose exec -T postgres psql -U postgres -v ON_ERROR_STOP=1 -v a="$A" -v m="$M" -v e="$E" <<'SQL'
CREATE ROLE stuvpayments_migrator LOGIN PASSWORD :'m';
CREATE ROLE stuvpayments_app LOGIN PASSWORD :'a';
CREATE DATABASE stuvpayments OWNER stuvpayments_migrator;
REVOKE ALL ON DATABASE stuvpayments FROM PUBLIC;
GRANT CONNECT ON DATABASE stuvpayments TO stuvpayments_app;
CREATE ROLE erp_tenant NOLOGIN;
CREATE ROLE stuverp_app LOGIN PASSWORD :'e';
GRANT erp_tenant TO stuverp_app WITH ADMIN OPTION;
CREATE DATABASE stuverp OWNER stuverp_app;
REVOKE ALL ON DATABASE stuverp FROM PUBLIC;
GRANT CONNECT ON DATABASE stuverp TO stuverp_app;
\connect stuvpayments
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuvpayments_migrator;
ALTER ROLE stuvpayments_app SET statement_timeout = '10s';
ALTER ROLE stuvpayments_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE stuvpayments_app SET lock_timeout = '5s';
\connect stuverp
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO stuverp_app;
GRANT USAGE ON SCHEMA public TO erp_tenant;
SQL
unset A M E
```

## 6. Servidor: respaldo e importación del CMS antiguo
Pasos 1 y 2 de `RETIRO-CMS-LARAVEL.md` (están en `/opt/stuvvion/RETIRO-CMS-LARAVEL.md`). La importación debe terminar con código `0`; con `3` revisa `warnings`.
Comprueba en Studio que el contenido está en el equipo correcto. **No sigas sin esto: el paso 7 corta Laravel.**

## 7. Servidor: certificado, Nginx y Management
```bash
cd /opt/stuvvion
sudo bash scripts/issue-cert.sh stuvvion.com TU_CORREO
docker compose up -d --no-deps --force-recreate nginx management-api
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```
Corte de uno o dos minutos.

## 8. Mac: publicar con etiquetas
```bash
release() {
  local R=repos/stuvvion-corp/$1 ID RUN OK
  ID=$(gh api $R/rulesets --jq '.[]|select(.name=="protect-release-tags").id')
  [ -n "$ID" ] && gh api -X PUT $R/rulesets/$ID -f enforcement=disabled >/dev/null
  gh api $R/git/refs -f ref=refs/tags/$2 -f sha="$(gh api $R/commits/main --jq .sha)" >/dev/null; OK=$?
  [ -n "$ID" ] && gh api -X PUT $R/rulesets/$ID -f enforcement=active >/dev/null
  [ $OK -eq 0 ] || return 1
  sleep 20
  RUN=$(gh run list -R stuvvion-corp/$1 --branch $2 -L 1 --json databaseId -q '.[0].databaseId')
  gh run watch $RUN -R stuvvion-corp/$1 --exit-status
}
release management v1.0.25 && release manager v1.0.35
release stuvpayments-api v1.0.0
release stuverp v1.0.1
release stuverp-app v1.0.0
```
Entre Management y Manager el pago con tarjeta falla unos minutos sin cobrar nada. Si un `release` falla, la etiqueta ya quedó creada: corrige y usa la siguiente versión.

## 9. Comprobar (Mac)
```bash
for u in https://payments.stuvvion.com/api/v1/obligations https://pay.stuvvion.com/p/no-existe https://erp.stuvvion.com/ https://erp.stuvvion.com/api/v1/hr/me/access \
         https://cms.stuvvion.com/up https://cms.stuvvion.com/v2/openapi.json https://cms.stuvvion.com/api/v1/posts https://cms.stuvvion.com/graphql https://cms.stuvvion.com/; do
  echo "$(curl -s -o /dev/null -w '%{http_code}' $u) $u"; done
```
Esperado, en orden: `401 404 200 401 200 200 401 410 302`. Prueba los cobros con las **claves de prueba** de Nuvei; no pongas las de producción hasta que el 3DS esté probado.

## 10. Servidor: detener Laravel
Solo si todo salió bien. No borra datos.
```bash
cd /opt/stuvvion && docker compose --profile cms-legacy stop cms-scheduler cms-queue cms redis-apps
docker compose ps --format '{{.Service}} {{.Status}}'
```
Vuelta atrás: `RETIRO-CMS-LARAVEL.md`, usando `docker-compose.yml.antes` y `config/nginx.conf.antes` del paso 4 (son los archivos anteriores al cambio).
