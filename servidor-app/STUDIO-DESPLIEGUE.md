# StuvGraph Studio + stuvgraph-api · despliegue en studio.stuvvion.com

Resultado: **Studio** en `https://studio.stuvvion.com/{tenant}` (`{tenant}` = slug del proyecto), **API** en
`https://cms.stuvvion.com/v2`, login con la cuenta de cliente de Management (formulario propio o "Entrar con mi cuenta de
Stuvvion"), y el botón **Abrir** de StuvGraph en Manager entrando en Studio. El CMS PHP sigue en `https://cms.stuvvion.com/`
hasta el corte.

Convenciones: **[Mac]** = tu terminal (zsh, repos en `~/IdeaProjects`). **[Servidor]** = sesión SSM/SSH como `ubuntu`
en `/opt/stuvvion`. Copia cada bloque entero. Ningún paso muestra secretos.

Orden: 0 validar → 1 PRs → 2 DNS → 3 Terraform → 4 GitHub → 5 `.env` → 6 archivos, Nginx y certificado →
7 API → 8 Studio → 9 Management → 10 comprobación. Rollback al final.

---

## 0. Validar lo que hay desplegado

[Mac]

```bash
dig +short A studio.stuvvion.com @1.1.1.1; dig +short A cms.stuvvion.com @1.1.1.1
aws ecr describe-images --repository-name stuvvion/stuvgraph-api --region us-east-1 --query 'imageDetails[].imageTags[]' --output text
aws ecr describe-repositories --repository-names stuvvion/stuvgraph-app --region us-east-1 --query 'repositories[0].repositoryUri' --output text
gh variable list --repo stuvvion-corp/stuvgraph-app
curl -s -o /dev/null -w 'v2 session: %{http_code}\n' https://cms.stuvvion.com/v2/api/v1/session
```

[Servidor]

```bash
sudo -iu ubuntu
cd /opt/stuvvion
ls config.env .env 2>/dev/null
docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
F=$( [ -f config.env ] && echo config.env || echo .env ); echo "archivo: $F"
grep -E '^(COMPOSE_PROFILES|GRAPH_TAG|STUVGRAPH_APP_TAG|MANAGEMENT_TAG|MANAGER_WEB_TAG|CMS_TAG|CORS_ALLOWED_ORIGINS|GRAPH_CORS_ALLOWED_ORIGINS|TENANT_LAUNCH_STUVGRAPH_URL|MEDIA_BUCKET|MEDIA_PUBLIC_BASE_URL)=' "$F"
docker compose exec -T graph-api sh -c 'for v in STUVGRAPH_ENCRYPTION_KEY MANAGEMENT_CLIENT_ID MANAGEMENT_CLIENT_SECRET MEDIA_BUCKET; do eval x=\$$v; if [ -n "$x" ]; then echo "$v=definida"; else echo "$v=VACIA"; fi; done'
docker compose logs --tail=200 graph-api | grep -Ei 'migrat|started|error' | tail -8
sudo openssl x509 -in /etc/letsencrypt/live/stuvvion.com/fullchain.pem -noout -ext subjectAltName -enddate
```

Pega las dos salidas en el hilo antes de seguir. Lo que deben mostrar al terminar está en el paso 10.

## 1. Fusionar los PRs (en GitHub)

En este orden: **stuvgraph-api #5**, **stuvgraph-app #2** y el PR de **stuvvion-infra** que trae este archivo.

## 2. DNS en IONOS [navegador, luego Mac]

IONOS → Dominios y SSL → `stuvvion.com` → DNS → **Añadir registro** → tipo **A**, nombre de host `studio`, apunta a la
**misma IP** que muestra `dig +short A cms.stuvvion.com` del paso 0, TTL 1 hora → Guardar. No crees registro AAAA.

```bash
dig +short A studio.stuvvion.com @ns1090.ui-dns.biz
dig +short A studio.stuvvion.com @1.1.1.1
```

Ambos deben imprimir la IP de `cms`. El segundo puede tardar unos minutos.

## 3. Terraform [Mac]

```bash
cd ~/IdeaProjects/stuvvion-infra && git checkout main && git pull
cd infra-terraform && grep -n 'stuvgraph-app' terraform.tfvars || echo FALTA
```

Si imprime `FALTA`, abre `terraform.tfvars` (`open -e terraform.tfvars`) y dentro de `github_repositories = { ... }` añade
esta línea junto a las demás, guarda y cierra:

```hcl
  "stuvvion-corp/stuvgraph-app" = "1426186457"
```

Si en `terraform.tfvars` tienes `media_cors_origins = [...]` escrito a mano, añade `"https://studio.stuvvion.com"` a la lista.

```bash
terraform fmt -check && terraform validate && terraform plan -out=studio.tfplan
```

Cambios aceptables, y nada más:

- `aws_s3_bucket_cors_configuration.media`: cambia (añade `https://studio.stuvvion.com`).
- Solo si el paso P1 de la guía anterior no se aplicó: se crean `aws_ecr_repository.app["stuvgraph-app"]` y
  `aws_ecr_lifecycle_policy.app["stuvgraph-app"]`, y cambian `aws_iam_role.github_deploy` y `aws_iam_role_policy.gh`.

Si aparece `destroy`, `must be replaced` o un cambio en `aws_instance`, detente y pega el plan en el hilo. Si cuadra:

```bash
terraform apply studio.tfplan
terraform output -raw github_deploy_role_arn; echo
```

## 4. Variables de GitHub de stuvgraph-app [Mac]

Solo si el paso 0 no listó `AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID`. Sustituye `<ARN>` por la salida del paso 3:

```bash
gh variable set AWS_DEPLOY_ROLE_ARN --repo stuvvion-corp/stuvgraph-app --body '<ARN>'
gh variable set APP_INSTANCE_ID --repo stuvvion-corp/stuvgraph-app --body 'i-0d351ee8cdc505bdc'
gh variable list --repo stuvvion-corp/stuvgraph-app
```

## 5. Configuración del servidor [Servidor]

Añade los orígenes de Studio y el tag del panel. `TENANT_LAUNCH_STUVGRAPH_URL` se cambia en el paso 9, cuando Studio ya responda.

```bash
cd /opt/stuvvion
F=$( [ -f config.env ] && echo config.env || echo .env ); echo "$F"
cp "$F" "$F.bak-$(date +%Y%m%d-%H%M)"
addorigin() {
  if ! grep -q "^$1=" "$F"; then echo "$1=$2" >> "$F"
  elif grep -q "^$1=$" "$F"; then sed -i "s|^$1=$|$1=$2|" "$F"
  elif ! grep -q "^$1=.*$2" "$F"; then sed -i "s|^\($1=.*\)$|\1,$2|" "$F"; fi
}
addorigin CORS_ALLOWED_ORIGINS https://studio.stuvvion.com
addorigin GRAPH_CORS_ALLOWED_ORIGINS https://studio.stuvvion.com
grep -q '^STUVGRAPH_APP_TAG=' "$F" || echo 'STUVGRAPH_APP_TAG=0.0.0' >> "$F"
grep -E '^(CORS_ALLOWED_ORIGINS|GRAPH_CORS_ALLOWED_ORIGINS|STUVGRAPH_APP_TAG)=' "$F"
if [ "$F" = config.env ]; then ./scripts/render-env.sh; fi
```

Las dos primeras líneas deben terminar (o contener) `https://studio.stuvvion.com`.

Si en el paso 0 `STUVGRAPH_ENCRYPTION_KEY` salió `VACIA`, el canje de Manager no funcionará (responde 503). Créala así,
**solo si salió VACIA** (si ya existe, no la regeneres: los secretos de webhooks dejarían de leerse):

- Sin `config.env`: `echo "STUVGRAPH_ENCRYPTION_KEY=$(openssl rand -base64 32)" >> .env`
- Con `config.env` (secretos en SSM):
  `aws ssm put-parameter --region us-east-1 --name /stuvvion/prod/STUVGRAPH_ENCRYPTION_KEY --type SecureString --value "$(openssl rand -base64 32)" && ./scripts/render-env.sh`

Si `MANAGEMENT_CLIENT_ID` o `MANAGEMENT_CLIENT_SECRET` salieron `VACIA`: en **Manager → Credenciales**, en la cuenta de
servicio `stuvvion-stuvgraph` (app `stuvgraph`), marca los scopes `tenant:sso:validate`, `entitlements:read` y
`usage:write`, rota el secreto y guárdalo como `GRAPH_MANAGEMENT_CLIENT_ID=stuvvion-stuvgraph` (en `$F`) y
`GRAPH_MANAGEMENT_CLIENT_SECRET` (en `.env`, o en SSM con `put-parameter` como arriba si usas `config.env`).

## 6. Archivos, Nginx y certificado

[Mac]

```bash
cd ~/IdeaProjects/stuvvion-infra && git checkout main && git pull
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude '*.env'
```

[Servidor]

```bash
cd /opt/stuvvion
for f in docker-compose.yml config/nginx.conf scripts/deploy.sh scripts/issue-cert.sh; do cp "$f" "$f.bak-$(date +%Y%m%d-%H%M)"; done
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env'
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
chmod 750 scripts/*.sh
docker compose config --quiet && echo compose-ok
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

Amplía el certificado con `studio.stuvvion.com` **sin detener Nginx** (validación por la carpeta ACME que ya sirve el puerto 80):

```bash
sudo certbot certonly --webroot -w /opt/stuvvion/acme --cert-name stuvvion.com --expand --non-interactive \
  -d api.stuvvion.com -d shop.stuvvion.com -d cms.stuvvion.com -d manager.stuvvion.com -d studio.stuvvion.com \
  --deploy-hook "docker compose -f /opt/stuvvion/docker-compose.yml exec -T nginx nginx -s reload"
sudo openssl x509 -in /etc/letsencrypt/live/stuvvion.com/fullchain.pem -noout -ext subjectAltName
```

La última línea debe incluir `DNS:studio.stuvvion.com`. Si certbot dice que el reto falló, el DNS del paso 2 aún no
propagó: espera 5 minutos y repite. A partir de aquí las renovaciones también usan esa carpeta (sin cortar Nginx).

## 7. Nueva versión de la API (stuvgraph-api) [Mac]

```bash
cd ~/IdeaProjects/stuvgraph-api && git checkout main && git pull
git tag v0.2.0 && git push origin v0.2.0
sleep 15; gh run watch --repo stuvvion-corp/stuvgraph-api "$(gh run list --repo stuvvion-corp/stuvgraph-api --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
```

El workflow prueba, publica `stuvvion/stuvgraph-api:0.2.0` y ejecuta `deploy.sh graph-api 0.2.0`. Si el paso de SSM
falla, despliega a mano [Servidor]: `/opt/stuvvion/scripts/deploy.sh graph-api 0.2.0`.

[Servidor]

```bash
cd /opt/stuvvion && docker compose ps graph-api
docker compose logs --tail=300 graph-api | grep -Ei 'migrat|started|error' | tail -8
```

Debe estar `healthy`. Si la versión anterior era la 0.1.0 verás las migraciones nuevas aplicadas (webhooks, medios, compatibilidad).

## 8. Primera versión de Studio (stuvgraph-app) [Mac]

```bash
cd ~/IdeaProjects/stuvgraph-app && git checkout main && git pull
git tag v0.2.0 && git push origin v0.2.0
sleep 15; gh run watch --repo stuvvion-corp/stuvgraph-app "$(gh run list --repo stuvvion-corp/stuvgraph-app --workflow deploy.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
curl -s -o /dev/null -w 'studio: %{http_code}\n' https://studio.stuvvion.com/
```

Debe imprimir `studio: 200`. Si el paso de SSM falla, [Servidor]: `/opt/stuvvion/scripts/deploy.sh stuvgraph-app 0.2.0`.

## 9. Management: CORS y botón "Abrir" hacia Studio [Servidor]

```bash
cd /opt/stuvvion
F=$( [ -f config.env ] && echo config.env || echo .env )
cp "$F" "$F.bak-$(date +%Y%m%d-%H%M)"
if grep -q '^TENANT_LAUNCH_STUVGRAPH_URL=' "$F"; then sed -i 's|^TENANT_LAUNCH_STUVGRAPH_URL=.*|TENANT_LAUNCH_STUVGRAPH_URL=https://studio.stuvvion.com/sso|' "$F"; else echo 'TENANT_LAUNCH_STUVGRAPH_URL=https://studio.stuvvion.com/sso' >> "$F"; fi
grep -E '^TENANT_LAUNCH_STUVGRAPH_URL=' "$F"
if [ "$F" = config.env ]; then ./scripts/render-env.sh; fi
docker compose up -d --no-deps management-api
sleep 40; docker compose ps management-api
```

Recrea solo Management (unos 30 s sin login). Desde aquí **Abrir** en Manager lleva a Studio, no al CMS PHP.

## 10. Comprobación [Mac]

```bash
curl -s -o /dev/null -w 'studio %{http_code}\n' https://studio.stuvvion.com/acme
curl -sI https://studio.stuvvion.com/ | grep -i content-security-policy | cut -c1-120
curl -s -o /dev/null -w 'cors mgmt %{http_code}\n' -X OPTIONS https://api.stuvvion.com/api/v1/tenant/auth/login -H 'Origin: https://studio.stuvvion.com' -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type'
curl -s -D - -o /dev/null -X OPTIONS https://cms.stuvvion.com/v2/api/v1/session -H 'Origin: https://studio.stuvvion.com' -H 'Access-Control-Request-Method: GET' -H 'Access-Control-Request-Headers: authorization,x-project-id,x-correlation-id' | grep -i -E '^HTTP|access-control-allow-origin'
curl -s -w ' sso %{http_code}\n' -X POST https://cms.stuvvion.com/v2/api/v1/sso/exchange -H 'Content-Type: application/json' -d '{"code":"codigo-de-prueba-invalido-0000"}'
curl -s -o /dev/null -w 'cms php %{http_code}\n' https://cms.stuvvion.com/
```

Esperado: `studio 200`; CSP con `connect-src 'self' https://api.stuvvion.com https://cms.stuvvion.com …`; `cors mgmt 200`;
`HTTP/2 200` con `access-control-allow-origin: https://studio.stuvvion.com`; `{"code":"invalid_code",…} sso 401`
(un `503` = falta `STUVGRAPH_ENCRYPTION_KEY`); `cms php` igual que antes.

En el navegador:

1. `https://studio.stuvvion.com/` → formulario → entra con un usuario cliente → crea o elige un proyecto → la URL queda `https://studio.stuvvion.com/<slug>`.
2. Cierra la pestaña. En `https://manager.stuvvion.com` entra como cliente → **Apps** → **Abrir** en StuvGraph → debe abrir Studio ya dentro.
3. En Studio, **Entrar con mi cuenta de Stuvvion (Manager)** desde una pestaña con Manager abierto → vuelve dentro sin pedir contraseña.

## Rollback [Servidor]

- Panel: `/opt/stuvvion/scripts/deploy.sh stuvgraph-app <tag-anterior>` o `docker compose stop stuvgraph-app` (solo `studio.` deja de responder).
- API: `/opt/stuvvion/scripts/deploy.sh graph-api 0.1.0` (las tablas nuevas no molestan a la versión anterior).
- "Abrir" de vuelta al CMS PHP: restaura `TENANT_LAUNCH_STUVGRAPH_URL=https://cms.stuvvion.com/management/sso` en `$F` y `docker compose up -d --no-deps management-api`.
- Archivos: `cp config/nginx.conf.bak-<fecha> config/nginx.conf && docker compose exec nginx nginx -s reload` (y lo mismo con `docker-compose.yml`).
