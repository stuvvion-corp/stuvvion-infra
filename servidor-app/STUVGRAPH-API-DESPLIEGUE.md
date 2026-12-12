# StuvGraph 2 (stuvgraph-api) · primer despliegue paso a paso

Comandos exactos y en orden. Convive con el CMS PHP actual (`cms`): la versión nueva se publica en
`https://cms.<dominio>/v2/api/...` y `https://cms.<dominio>/v2/graphql`; `/` sigue yendo al CMS PHP.
No hay cambios de DNS ni de certificados.

Quién ejecuta: **tú**, desde tu equipo (con AWS CLI y credenciales de administrador) y por SSM en el servidor.
Pasos que tocan producción: 3 (IAM/ECR con Terraform), 7 (reinicio breve de PostgreSQL), 9 (despliegue).

Duración aproximada: 40 min. Corte de servicio: ~30 s en el paso 7 (reinicio de PostgreSQL).

---

## 0. Variables de tu sesión (en tu equipo)

Ejecuta esto en la terminal de tu equipo, dentro de tu copia de `stuvvion-infra`, en la rama ya fusionada (`main`):

```bash
cd ~/stuvvion-infra          # ajusta a la ruta de tu copia
git checkout main && git pull
cd infra-terraform
export AWS_REGION=us-east-1
export APP_ID=$(terraform output -raw app_instance_id)
export BUCKET=$(terraform output -raw backups_bucket)
echo "APP_ID=$APP_ID BUCKET=$BUCKET"
cd ..
```

Las dos variables deben imprimir un valor (`i-...` y el nombre del bucket). Si salen vacías, ejecuta antes `terraform init`.

## 1. Agregar el repositorio a Terraform (tu `terraform.tfvars` real)

Abre `infra-terraform/terraform.tfvars` (el real, no el `.example`) y añade `stuvgraph-api` a la lista
`github_repositories`, junto a los que ya tienes:

```hcl
github_repositories = [
  "stuvvion-corp/management",
  "stuvvion-corp/stuvcommerce",
  "stuvvion-corp/stuvgraph-cms",
  "stuvvion-corp/stuvgraph-api",   # ← nueva línea
  # ...deja el resto de líneas que ya tengas
]
```

`app_repositories` (repositorios ECR) ya incluye `stuvgraph-api` por defecto en `variables.tf`. Si en tu
`terraform.tfvars` tienes `app_repositories = [...]` definido a mano, añade también `"stuvgraph-api"` ahí.

## 2. Plan de Terraform (solo lectura)

```bash
cd infra-terraform
terraform init
terraform fmt -check
terraform validate
terraform plan -out tf.plan
```

El plan debe mostrar **solo** esto (nada destruido, ninguna EC2 reemplazada):

- `+ aws_ecr_repository.app["stuvgraph-api"]` y su política de ciclo de vida.
- `+ aws_iam_role_policy.bedrock_invoke` (rol del nodo: `bedrock:InvokeModel` y `InvokeModelWithResponseStream`, solo Claude Sonnet 5.5 y Titan Embeddings V2).
- `~ aws_iam_role.github_deploy` (o su política): se añade `stuvvion-corp/stuvgraph-api` a la confianza OIDC.

Si aparece cualquier `destroy` o `must be replaced` sobre `aws_instance`, **detente** y no apliques.

## 3. Aplicar Terraform

```bash
terraform apply tf.plan
terraform output ecr_repositories      # debe listar stuvgraph-api
terraform output github_deploy_role_arn
cd ..
```

Guarda el valor de `github_deploy_role_arn` para el paso 5.

## 4. Habilitar los modelos en Amazon Bedrock (consola, una sola vez)

1. Entra a la consola de AWS en la región **us-east-1 (N. Virginia)**.
2. Abre **Amazon Bedrock → Model catalog**.
3. Busca **Claude Sonnet 5.5** (Anthropic) y ábrelo. Si muestra un formulario de caso de uso de Anthropic
   ("Submit use case details"), complétalo y envíalo. Es una sola vez por cuenta.
4. Busca **Titan Text Embeddings V2** (Amazon) y comprueba que figura como disponible.

Prueba desde tu equipo que la cuenta ya puede invocar (cuesta fracciones de centavo):

```bash
aws bedrock-runtime converse --region us-east-1 \
  --model-id us.anthropic.claude-sonnet-5-5 \
  --messages '[{"role":"user","content":[{"text":"Responde solo: ok"}]}]' \
  --query 'output.message.content[0].text' --output text
```

Debe imprimir `ok`. Hazla con tu usuario administrador: la primera invocación de un modelo de Anthropic con un usuario que tiene permisos de AWS Marketplace es la que deja el modelo habilitado para toda la cuenta; el rol del servidor no tiene esos permisos a propósito. Si devuelve `AccessDeniedException` con texto sobre *model access* o *use case*, falta el punto 3.

## 5. Variables del repositorio `stuvgraph-api` en GitHub

En GitHub: **stuvvion-corp/stuvgraph-api → Settings → Secrets and variables → Actions → pestaña Variables → New repository variable**. Crea dos:

| Nombre | Valor |
|---|---|
| `AWS_DEPLOY_ROLE_ARN` | El `github_deploy_role_arn` del paso 3 (el mismo que usan `management` y `stuvcommerce`). |
| `APP_INSTANCE_ID` | El valor de `$APP_ID` del paso 0. |

Son variables (no secretos): ninguno de los dos valores es sensible.

## 6. Preparar el servidor: `.env` primero, luego archivos

**Importante:** el `.env` se completa ANTES de copiar el nuevo `docker-compose.yml`. El compose nuevo exige
`GRAPH_TAG` y las contraseñas nuevas; si copias primero el compose, cualquier `docker compose` (incluido un
despliegue de otro servicio) fallará hasta que existan.

### 6.1 Cuenta de servicio en Manager

En Manager (superadmin) crea una cuenta de servicio para StuvGraph 2, igual que la de StuvCommerce:

- Client ID: `stuvvion-stuvgraph`
- Permisos (scopes): `entitlements:read` y `usage:write`
- Aplicación: `stuvgraph`

Copia el *client secret* que te muestra (solo se muestra una vez). No lo pegues en el chat.

### 6.2 Subir los archivos al bucket (desde tu equipo)

```bash
cd ~/stuvvion-infra    # raíz del repositorio, rama main actualizada
aws s3 cp servidor-app/ "s3://$BUCKET/sync/servidor-app/" --recursive --sse AES256 \
  --exclude ".env*" --exclude "*.md"
aws s3 ls "s3://$BUCKET/sync/servidor-app/" --recursive
```

Deben aparecer: `docker-compose.yml`, `config/nginx.conf`, `postgres/Dockerfile`,
`init/01-roles-and-databases.sh`, `init/02-stuvgraph-api.sh`, `scripts/deploy.sh` (y los demás scripts).

### 6.3 Entrar al servidor

```bash
aws ssm start-session --target "$APP_ID" --region us-east-1
```

Dentro de la sesión (todo lo que sigue en el paso 6 y 7 se ejecuta en el servidor):

```bash
sudo -iu ubuntu
cd /opt/stuvvion
BUCKET=$(grep '^BACKUP_BUCKET=' .env | cut -d= -f2)
echo "$BUCKET"
```

### 6.4 Respaldo antes de tocar nada

```bash
/opt/stuvvion/scripts/backup-db.sh
cp .env .env.bak-$(date +%Y%m%d)
cp docker-compose.yml docker-compose.yml.bak-$(date +%Y%m%d)
cp config/nginx.conf config/nginx.conf.bak-$(date +%Y%m%d)
cp scripts/deploy.sh scripts/deploy.sh.bak-$(date +%Y%m%d)
```

El respaldo debe terminar con líneas `OK management-...`, `OK stuvcommerce-...`, `OK stuvgraph-...`.

### 6.5 Añadir las líneas nuevas al `.env`

Genera las dos contraseñas de base de datos directamente en el archivo (no se muestran en pantalla):

```bash
cat >> .env <<EOF

# ---- StuvGraph 2 (stuvgraph-api)
GRAPH_TAG=0.1.0
STUVGRAPH_API_DB_APP_PASSWORD=$(openssl rand -hex 32)
STUVGRAPH_API_DB_MIGRATOR_PASSWORD=$(openssl rand -hex 32)
GRAPH_MANAGEMENT_CLIENT_ID=stuvvion-stuvgraph
GRAPH_MANAGEMENT_CLIENT_SECRET=
EOF
```

Ahora añade tú, con el editor, los dos valores que dependen de ti:

```bash
nano .env
```

- En `GRAPH_MANAGEMENT_CLIENT_SECRET=` pega el secreto del paso 6.1.
- Añade la línea `GRAPH_CORS_ALLOWED_ORIGINS=https://manager.<tu-dominio>` (los orígenes que llamarán a la API
  desde el navegador, separados por coma; normalmente el mismo valor que ya tienes en `CORS_ALLOWED_ORIGINS`).
- En `BACKUP_DATABASES=` añade `stuvgraph_api` al final, dentro de las comillas:
  `BACKUP_DATABASES="management stuvcommerce stuvgraph stuvgraph_api"`.

Guarda (Ctrl+O, Enter, Ctrl+X) y comprueba sin mostrar secretos:

```bash
chmod 600 .env
for v in GRAPH_TAG STUVGRAPH_API_DB_APP_PASSWORD STUVGRAPH_API_DB_MIGRATOR_PASSWORD \
         GRAPH_CORS_ALLOWED_ORIGINS GRAPH_MANAGEMENT_CLIENT_ID GRAPH_MANAGEMENT_CLIENT_SECRET; do
  grep -q "^$v=." .env && echo "OK  $v" || echo "FALTA $v"
done
```

Las seis líneas deben decir `OK`.

### 6.6 Descargar los archivos nuevos

```bash
aws s3 cp "s3://$BUCKET/sync/servidor-app/" /tmp/servidor-app/ --recursive --region us-east-1
cp /tmp/servidor-app/docker-compose.yml          /opt/stuvvion/docker-compose.yml
cp /tmp/servidor-app/config/nginx.conf           /opt/stuvvion/config/nginx.conf
cp /tmp/servidor-app/scripts/*.sh                /opt/stuvvion/scripts/
mkdir -p /opt/stuvvion/postgres
cp /tmp/servidor-app/postgres/Dockerfile         /opt/stuvvion/postgres/Dockerfile
cp /tmp/servidor-app/init/*.sh                   /opt/stuvvion/init/
chmod +x /opt/stuvvion/scripts/*.sh /opt/stuvvion/init/*.sh
rm -rf /tmp/servidor-app
docker compose config --quiet && echo "compose OK"
```

Debe imprimir `compose OK`. Si dice `required variable ... is missing a value`, vuelve a 6.5.

**No ejecutes todavía ningún `docker compose up`** (ni despliegues de otros servicios) hasta terminar el paso 7:
el compose ahora apunta a la imagen nueva de PostgreSQL y un `up` la reconstruiría y reiniciaría la base sin control.

## 7. PostgreSQL con pgvector (reinicio breve, ~30 s)

### 7.1 Construir la imagen (no corta el servicio)

```bash
cd /opt/stuvvion
docker compose build postgres
docker run --rm stuvvion/postgres-pgvector:17 sh -c 'ls /usr/local/share/postgresql/extension/vector.control && postgres --version'
```

Debe mostrar la ruta de `vector.control` y `postgres (PostgreSQL) 17.x`. Si la compilación falla, **detente**:
el servicio actual sigue intacto; restaura el compose con
`cp docker-compose.yml.bak-$(date +%Y%m%d) docker-compose.yml` y avísame con el error.

### 7.2 Recrear solo PostgreSQL (aquí está el corte de ~30 s)

```bash
docker compose up -d --no-deps postgres
for i in $(seq 1 30); do s=$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q postgres)"); echo "$s"; [ "$s" = healthy ] && break; sleep 2; done
docker compose ps
```

PostgreSQL debe quedar `healthy`. Los datos están en el volumen `data/pg`, que no cambia. Las APIs se reconectan solas;
si alguna queda `unhealthy` tras 2 minutos: `docker compose restart <servicio>`.

### 7.3 Crear la base `stuvgraph_api`, sus roles y la extensión

El script `init/02-stuvgraph-api.sh` solo corre en un volumen nuevo, así que en este servidor se ejecuta a mano.
(`init/` ya está montado en el contenedor). Las contraseñas llegan como variables del contenedor (no aparecen en pantalla):

```bash
docker compose exec -T postgres bash /docker-entrypoint-initdb.d/02-stuvgraph-api.sh
```

Comprueba:

```bash
docker compose exec -T postgres psql -U postgres -d stuvgraph_api -c "SELECT extname, extversion FROM pg_extension WHERE extname='vector';"
docker compose exec -T postgres psql -U postgres -c "\du stuvgraph_api_*"
```

Debe mostrar `vector | 0.8.7` y los roles `stuvgraph_api_app` y `stuvgraph_api_migrator`.
Las tablas las crea la propia aplicación (Flyway) en su primer arranque.

Sal del servidor: `exit` (dos veces).

## 8. Primera versión de `stuvgraph-api`

Requisito: el PR de `stuvgraph-api` fusionado en `main`. Desde tu equipo:

```bash
cd ~/stuvgraph-api           # tu copia del repositorio
git checkout main && git pull
git tag -a v0.1.0 -m "StuvGraph 2 v0.1.0"
git push origin v0.1.0
```

Esto lanza el workflow **Release** (GitHub → stuvgraph-api → Actions): tests → imagen `linux/arm64` en ECR
`stuvvion/stuvgraph-api:0.1.0` → `deploy.sh graph-api 0.1.0` en el servidor por SSM. Tarda ~10–15 min
(la compilación ARM64 por emulación es la parte lenta). El paso final debe imprimir `deployed graph-api 0.1.0`.

## 9. Publicar `/v2/` en Nginx

Una vez `graph-api` está `healthy`, entra otra vez al servidor y recarga Nginx (sin corte):

```bash
aws ssm start-session --target "$APP_ID" --region us-east-1
sudo -iu ubuntu
cd /opt/stuvvion
docker compose ps graph-api                      # debe decir (healthy)
docker compose exec nginx nginx -t               # debe decir "syntax is ok" y "test is successful"
docker compose exec nginx nginx -s reload
docker compose logs --tail=50 graph-api | grep -iE "error|exception|Started" 
```

Debe aparecer `Started StuvgraphApplication` y ningún `ERROR`.

## 10. Verificación final (desde tu equipo)

```bash
DOM=cms.tu-dominio.com     # pon tu dominio real del CMS
curl -s -o /dev/null -w "%{http_code}\n" "https://$DOM/"                          # 200/302: CMS PHP intacto
curl -s -o /dev/null -w "%{http_code}\n" "https://$DOM/v2/api/v1/content-types"   # 401: API nueva viva y protegida
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H 'Content-Type: application/json' \
     -d '{"query":"{ __typename }"}' "https://$DOM/v2/graphql"                       # 401: GraphQL vivo y protegido
curl -s -o /dev/null -w "%{http_code}\n" "https://$DOM/v2/actuator/health"          # 404: actuator NO expuesto
```

Prueba funcional con una clave de API real de un proyecto (créala en el editor; empieza por `cms_live_`):

```bash
KEY=cms_live_xxxxxxxx      # tu clave; no la compartas
curl -s -H "Authorization: Bearer $KEY" "https://$DOM/v2/api/v1/content-types" | head -c 400; echo
```

## Si algo sale mal (rollback)

- **graph-api no arranca:** no afecta a los demás servicios. Mira `docker compose logs --tail=200 graph-api`.
  Para retirarlo temporalmente: `docker compose stop graph-api` (Nginx sigue sirviendo el CMS PHP; `/v2/` devolverá 502).
- **Volver a la versión anterior de graph-api:** `/opt/stuvvion/scripts/deploy.sh graph-api <tag-anterior>`.
- **Volver a PostgreSQL sin pgvector** (solo si 7.2 dio problemas): 
  `cp docker-compose.yml.bak-<fecha> docker-compose.yml && docker compose up -d --no-deps postgres`.
  Los datos no se pierden (mismo volumen). La base `stuvgraph_api` quedaría sin poder usar la extensión.
- **Nginx no recarga:** `cp config/nginx.conf.bak-<fecha> config/nginx.conf && docker compose exec nginx nginx -s reload`.

## Fase 2 (dos nodos)

Cuando PostgreSQL pase al nodo DB (`MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`), `servidor-db/docker-compose.yml`
debe usar la misma imagen con pgvector (`postgres/Dockerfile`) y `BACKUP_DATABASES` debe incluir `stuvgraph_api`.
Ese cambio aún **no** está hecho en `servidor-db/`.
