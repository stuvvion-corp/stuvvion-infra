# StuvGraph 2 (stuvgraph-api) · primer despliegue paso a paso

Comandos exactos y en orden. StuvGraph 2 convive con el CMS PHP actual (`cms`): la versión nueva se publica en
`https://cms.stuvvion.com/v2/api/...` y `https://cms.stuvvion.com/v2/graphql`, y `/` sigue yendo al CMS PHP.
No hay cambios de DNS ni de certificados.

Cada bloque indica **dónde** se ejecuta (E-13): **[Mac]** en tu terminal (git, gh, terraform, aws) o
**[Servidor]** dentro de la sesión SSM como `ubuntu` (docker compose, deploy.sh).
Los bloques [Mac] no llevan comentarios con `#` ni comodines sin comillas, para que zsh no falle (E-29).

Pasos que tocan producción: 3 (IAM/ECR/OIDC con Terraform), 7.2 (reinicio de PostgreSQL de ~30 s) y 8 (despliegue).
Duración aproximada: 45 min.

Valores usados (tomados de `docs/documentation-deploy.md`; si alguno cambió, corrígelo en el paso 0):

| Dato | Valor |
|---|---|
| Instancia APP | `i-0d351ee8cdc505bdc` |
| Bucket (respaldos + sincronización) | `stuvvion-db-backups-prod` |
| Registro ECR | `360992044542.dkr.ecr.us-east-1.amazonaws.com` |
| ID de la organización `stuvvion-corp` | `225343292` |
| ID del repositorio `stuvvion-corp/stuvgraph-api` | `1493447441` |

---

## 0. Variables de tu sesión [Mac]

Ajusta la ruta si tus repositorios no están en `~/IdeaProjects`:

```bash
export AWS_REGION=us-east-1
export INFRA=~/IdeaProjects/stuvvion-infra
export GRAPH=~/IdeaProjects/stuvgraph-api
cd "$INFRA" && git checkout main && git pull && git status --short
```

`git status --short` debe salir vacío.

## 1. Añadir el repositorio a la confianza OIDC [Mac]

Abre `infra-terraform/terraform.tfvars` (el real, no el `.example`):

```bash
cd "$INFRA/infra-terraform" && open -e terraform.tfvars
```

Dentro del bloque `github_repositories = { ... }` añade esta línea junto a las demás (no borres ninguna):

```hcl
  "stuvvion-corp/stuvgraph-api" = "1493447441"
```

`github_owner_id` ya debe ser `"225343292"`. El repositorio ECR `stuvgraph-api` ya está en `app_repositories`
(por defecto, en `variables.tf`). Si en tu `terraform.tfvars` tienes `app_repositories = [...]` escrito a mano,
añade también `"stuvgraph-api"` ahí. Guarda y cierra.

## 2. Plan de Terraform (solo lectura) [Mac]

```bash
cd "$INFRA/infra-terraform" && terraform init && terraform fmt -check && terraform validate && terraform plan -out tf.plan
```

El plan debe mostrar **solo** esto, y terminar en algo como `Plan: 3 to add, 1 to change, 0 to destroy`:

- `aws_ecr_repository.app["stuvgraph-api"]` y `aws_ecr_lifecycle_policy.app["stuvgraph-api"]` (se crean).
- `aws_iam_role_policy.bedrock_invoke` (se crea): el servidor solo puede invocar Claude Sonnet 5.5 y Titan Embeddings V2.
- La política de confianza del rol de GitHub (`aws_iam_role.github_deploy`) cambia para incluir `stuvgraph-api`.

Si aparece cualquier `destroy`, `must be replaced` o un cambio sobre `aws_instance`, **detente** y no apliques.

## 3. Aplicar Terraform [Mac]

```bash
cd "$INFRA/infra-terraform" && terraform apply tf.plan && terraform output github_deploy_role_arn
```

```bash
aws ecr describe-repositories --repository-names stuvvion/stuvgraph-api --region us-east-1 --query 'repositories[0].repositoryUri' --output text
```

El segundo comando debe imprimir `360992044542.dkr.ecr.us-east-1.amazonaws.com/stuvvion/stuvgraph-api`.
Guarda el valor de `github_deploy_role_arn` para el paso 5.

## 4. Comprobar los modelos de Amazon Bedrock (una sola vez)

El modelo de texto por defecto es **Amazon Nova Lite** (barato y sin formulario de Anthropic; la cuenta no tiene
acceso a modelos de Anthropic). Los embeddings son **Titan Text Embeddings V2**. Ambos son modelos de Amazon y no
requieren solicitud de acceso.

Prueba **[Mac]** con tu usuario administrador (cuesta una fracción de centavo):

```bash
aws bedrock-runtime converse --region us-east-1 --model-id us.amazon.nova-lite-v1:0 --messages '[{"role":"user","content":[{"text":"Responde solo: ok"}]}]' --query 'output.message.content[0].text' --output text
```

Debe imprimir `ok`. Si devuelve `AccessDeniedException`, abre **Amazon Bedrock → Model catalog** en us-east-1,
busca **Nova Lite** y comprueba que aparece como disponible.

## 5. Variables del repositorio `stuvgraph-api` en GitHub [Mac]

Sustituye `<ARN del paso 3>` por el valor que imprimió `terraform output github_deploy_role_arn`:

```bash
gh variable set AWS_DEPLOY_ROLE_ARN --repo stuvvion-corp/stuvgraph-api --body '<ARN del paso 3>'
gh variable set APP_INSTANCE_ID --repo stuvvion-corp/stuvgraph-api --body 'i-0d351ee8cdc505bdc'
gh variable list --repo stuvvion-corp/stuvgraph-api
```

La lista debe mostrar las dos variables. Si en los demás repositorios tienes un ruleset que protege los tags `v*`,
créalo igual aquí: **GitHub → stuvgraph-api → Settings → Rules → Rulesets → New ruleset → New tag ruleset**,
*Target tags* `v*`, marcar *Restrict deletions* y *Block force pushes*, *Enforcement status: Active*. (En un repositorio
privado GitHub puede pedir el plan Team o Pro para esto; no bloquea el despliegue).

## 6. Preparar el servidor: primero `.env`, después archivos

El compose es seguro aunque falte algo de esto: `graph-api` está en el perfil opcional `stuvgraph2` (un
`docker compose up -d` sin nombre no lo toca), Nginx no depende de él, y PostgreSQL sigue con la imagen oficial
hasta que pongas `POSTGRES_IMAGE` en el paso 7. Aun así, completa el `.env` antes de copiar los archivos.

### 6.1 Cuenta de servicio en Manager

En Manager (superadmin) crea una cuenta de servicio para StuvGraph 2, igual que la de StuvCommerce:

- Client ID: `stuvvion-stuvgraph`
- Permisos (scopes): `entitlements:read` y `usage:write`
- Aplicación: `stuvgraph`

Copia el *client secret* que te muestra (solo se muestra una vez). No lo pegues en el chat.

### 6.2 Entrar al servidor [Mac → Servidor]

```bash
aws ssm start-session --target i-0d351ee8cdc505bdc --region us-east-1
```

Ya dentro:

```bash
sudo -iu ubuntu
cd /opt/stuvvion
```

### 6.3 Respaldo antes de tocar nada [Servidor]

```bash
/opt/stuvvion/scripts/backup-db.sh
D=$(date +%Y%m%d)
cp .env .env.bak-$D
cp docker-compose.yml docker-compose.yml.bak-$D
cp config/nginx.conf config/nginx.conf.bak-$D
cp scripts/deploy.sh scripts/deploy.sh.bak-$D
ls -1 .env.bak-$D docker-compose.yml.bak-$D config/nginx.conf.bak-$D scripts/deploy.sh.bak-$D
```

El respaldo debe terminar con líneas `OK management-...`, `OK stuvcommerce-...`, `OK stuvgraph-...`, y `ls` debe listar las cuatro copias.

### 6.4 Añadir las líneas nuevas al `.env` [Servidor]

Este bloque genera las dos contraseñas de base de datos directamente en el archivo (no se muestran):

```bash
cat >> .env <<EOF

# ---- StuvGraph 2 (stuvgraph-api)
GRAPH_TAG=0.0.0
STUVGRAPH_API_DB_APP_PASSWORD=$(openssl rand -hex 32)
STUVGRAPH_API_DB_MIGRATOR_PASSWORD=$(openssl rand -hex 32)
GRAPH_CORS_ALLOWED_ORIGINS=https://manager.stuvvion.com
GRAPH_MANAGEMENT_CLIENT_ID=stuvvion-stuvgraph
GRAPH_MANAGEMENT_CLIENT_SECRET=
EOF
sed -i 's/^BACKUP_DATABASES=.*/BACKUP_DATABASES="management stuvcommerce stuvgraph stuvgraph_api"/' .env
```

(`GRAPH_TAG=0.0.0` es un valor inicial; `deploy.sh` lo cambiará a `0.1.0` en el paso 8.)

Ahora pega el secreto del paso 6.1:

```bash
nano .env
```

Busca la línea `GRAPH_MANAGEMENT_CLIENT_SECRET=` (Ctrl+W para buscar), pega el secreto justo después del `=`,
y guarda con Ctrl+O, Enter, Ctrl+X. Comprueba sin mostrar secretos:

```bash
chmod 600 .env
for v in GRAPH_TAG STUVGRAPH_API_DB_APP_PASSWORD STUVGRAPH_API_DB_MIGRATOR_PASSWORD GRAPH_CORS_ALLOWED_ORIGINS GRAPH_MANAGEMENT_CLIENT_ID GRAPH_MANAGEMENT_CLIENT_SECRET; do grep -q "^$v=." .env && echo "OK    $v" || echo "FALTA $v"; done
grep '^BACKUP_DATABASES=' .env
```

Las seis líneas deben decir `OK` y la última mostrar `stuvgraph_api` al final.

### 6.5 Subir los archivos al bucket [Mac]

En **otra** terminal de tu Mac (deja abierta la sesión del servidor). Es el procedimiento de sincronización
habitual (`docs/documentation-deploy.md`, sección 8):

```bash
cd ~/IdeaProjects/stuvvion-infra && git pull && aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude '*.env' --region us-east-1
```

```bash
aws s3 ls s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --recursive | grep -E 'postgres/Dockerfile|02-stuvgraph-api|docker-compose.yml|nginx.conf|deploy.sh'
```

Deben aparecer esos cinco archivos.

### 6.6 Descargar los archivos en el servidor [Servidor]

De vuelta en la sesión del servidor:

```bash
cd /opt/stuvvion
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
chmod 750 scripts/*.sh init/*.sh
docker compose config --quiet && echo "compose OK"
```

Debe imprimir `compose OK`. Si dice `required variable ... is missing a value`, vuelve a 6.4.

Recarga Nginx con la configuración nueva (no necesita que `graph-api` exista; `/v2/` dará 502 hasta el paso 8):

```bash
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

## 7. PostgreSQL con pgvector [Servidor]

### 7.1 Construir la imagen (no corta el servicio)

```bash
cd /opt/stuvvion
docker build -t stuvvion/postgres-pgvector:17 /opt/stuvvion/postgres
docker run --rm stuvvion/postgres-pgvector:17 sh -c 'ls /usr/local/share/postgresql/extension/vector.control && postgres --version'
```

Debe mostrar la ruta de `vector.control` y `postgres (PostgreSQL) 17.x`. Si la compilación falla, **detente**:
el servicio actual sigue intacto (todavía usa la imagen oficial). Envíame el error.

### 7.2 Recrear solo PostgreSQL (corte de ~30 s)

```bash
echo 'POSTGRES_IMAGE=stuvvion/postgres-pgvector:17' >> .env
docker compose up -d --no-deps postgres
for i in $(seq 1 30); do s=$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q postgres)"); echo "$s"; [ "$s" = healthy ] && break; sleep 2; done
docker compose ps
```

PostgreSQL debe quedar `healthy`. Los datos están en `/opt/stuvvion/data/pg`, que no cambia. Las APIs se reconectan solas;
si alguna queda `unhealthy` después de 2 minutos: `docker compose restart <servicio>`.

### 7.3 Crear la base `stuvgraph_api`, sus roles y la extensión

`init/02-stuvgraph-api.sh` se ejecuta automáticamente solo en un volumen nuevo, así que en este servidor se lanza a mano.
`init/` ya está montado en el contenedor y las contraseñas llegan como variables del contenedor (no salen en pantalla):

```bash
docker compose exec -T postgres bash /docker-entrypoint-initdb.d/02-stuvgraph-api.sh
docker compose exec -T postgres psql -U postgres -d stuvgraph_api -c "SELECT extname, extversion FROM pg_extension WHERE extname='vector';"
docker compose exec -T postgres psql -U postgres -c '\du stuvgraph_api_*'
```

Debe mostrar `vector | 0.8.7` y los roles `stuvgraph_api_app` y `stuvgraph_api_migrator`.
Las tablas las crea la propia aplicación (Flyway) en su primer arranque.

## 8. Primera versión de `stuvgraph-api` [Mac]

Requisito: el PR de permisos de base de datos de `stuvgraph-api` (PR #2) fusionado en `main`. Antes de crear el tag,
la checklist de la sección 13 de `documentation-deploy.md`:

```bash
cd ~/IdeaProjects/stuvgraph-api && git checkout main && git pull && git status --short && ./gradlew --no-daemon clean test integrationTest
```

```bash
cd ~/IdeaProjects/stuvgraph-api && docker build --platform linux/arm64 -t stuvgraph-api:test .
```

Las pruebas deben terminar en `BUILD SUCCESSFUL` y la imagen construirse sin errores. Entonces:

```bash
cd ~/IdeaProjects/stuvgraph-api && git tag -a v0.1.0 -m "StuvGraph 2 v0.1.0" && git push origin v0.1.0
```

```bash
gh run watch --repo stuvvion-corp/stuvgraph-api $(gh run list --repo stuvvion-corp/stuvgraph-api --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')
```

El workflow **Release** compila, sube la imagen `stuvvion/stuvgraph-api:0.1.0` a ECR y ejecuta `deploy.sh graph-api 0.1.0`
en el servidor por SSM. Cuando `graph-api` queda sano, `deploy.sh` añade `stuvgraph2` a `COMPOSE_PROFILES` en el `.env`. Tarda unos 10–15 min. El último paso debe imprimir `deployed graph-api 0.1.0`.
Si falla, **no reutilices el tag** (E-21): corrige y usa `v0.1.1`.

## 9. Comprobar `graph-api` [Servidor]

```bash
cd /opt/stuvvion
docker compose ps graph-api
docker compose logs --tail=80 graph-api | grep -iE 'error|exception|Started'
grep '^COMPOSE_PROFILES=' .env
```

`graph-api` debe estar `(healthy)`, el log mostrar `Started StuvgraphApplication` sin `ERROR`, y `COMPOSE_PROFILES`
incluir `stuvgraph2`. Nginx no necesita recarga: resuelve `graph-api` en cada petición.

## 10. Verificación final [Mac]

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/v2/api/v1/content-types
curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' -d '{"query":"{ __typename }"}' https://cms.stuvvion.com/v2/graphql
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/v2/actuator/health
```

Resultados esperados, en orden: `200` o `302` (CMS PHP intacto), `401` (API nueva viva y protegida),
`401` (GraphQL vivo y protegido), `404` (actuator no expuesto).

Prueba funcional con una clave de API real de un proyecto (empieza por `cms_live_`; no la compartas):

```bash
read -rs KEY && curl -s -H "Authorization: Bearer $KEY" https://cms.stuvvion.com/v2/api/v1/content-types | head -c 400; echo
```

(`read -rs` espera a que pegues la clave y pulses Enter, sin mostrarla.)

## Si algo sale mal (rollback) [Servidor]

- **graph-api no arranca:** no afecta a los demás servicios. Mira `docker compose logs --tail=200 graph-api`.
  Para retirarlo temporalmente: `docker compose stop graph-api` (Nginx sigue sirviendo el CMS PHP; `/v2/` dará 502).
- **Volver a una versión anterior de graph-api:** `/opt/stuvvion/scripts/deploy.sh graph-api <tag-anterior>`.
- **Volver a PostgreSQL sin pgvector** (solo si 7.2 dio problemas):
  `sed -i '/^POSTGRES_IMAGE=/d' .env && docker compose up -d --no-deps postgres`.
  Los datos no se pierden (mismo volumen); `stuvgraph_api` quedaría sin poder usar la extensión.
- **Nginx no recarga:** `cp config/nginx.conf.bak-<fecha> config/nginx.conf && docker compose exec nginx nginx -s reload`.

## Fase 2 (dos nodos)

Cuando PostgreSQL pase al nodo DB (`docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`), `servidor-db/docker-compose.yml`
debe usar la misma imagen con pgvector (`servidor-app/postgres/Dockerfile`) y el `.env` del nodo DB debe incluir
`stuvgraph_api` en `BACKUP_DATABASES`. Ese cambio aún **no** está hecho en `servidor-db/`.

## Actualización: webhooks y medios (fase 3 de la migración)

Requiere: PR de stuvvion-infra con el bucket de medios fusionado y la versión de stuvgraph-api con webhooks y medios
publicada (tag). Orden: Terraform → `.env` → archivos → imagen.

### A. Terraform [Mac]

```bash
cd ~/IdeaProjects/stuvvion-infra && git checkout main && git pull
cd infra-terraform
terraform plan -out=media.tfplan
```

El plan debe **crear** solo: `aws_s3_bucket.media` y sus 7 recursos asociados (`ownership_controls`,
`public_access_block`, `server_side_encryption_configuration`, `versioning`, `lifecycle_configuration`,
`cors_configuration`, `policy`) y `aws_iam_role_policy.s3_media`. Si además cambia `aws_iam_role_policy.bedrock_invoke`
es porque `terraform.tfvars` no fija el modelo de chat y pasa al valor por defecto Nova Lite (es lo esperado).
No debe **destruir** nada. Si todo cuadra:

```bash
terraform apply media.tfplan
terraform output -raw media_bucket
```

Copia el nombre del bucket que imprime la última línea (no es un secreto).

### B. Variables nuevas en `.env` [Servidor]

```bash
sudo -iu ubuntu
cd /opt/stuvvion
cp .env .env.bak-$(date +%Y%m%d-%H%M)
grep -c '^STUVGRAPH_ENCRYPTION_KEY=' .env
```

Si el último comando imprime `0`, genera la clave en el servidor (no se muestra en pantalla):

```bash
echo "STUVGRAPH_ENCRYPTION_KEY=$(openssl rand -base64 32)" >> .env
```

Si el servidor ya usa secretos en SSM (existe `/opt/stuvvion/config.env`), la clave va a Parameter Store como
`STUVGRAPH_ENCRYPTION_KEY` (SecureString) en lugar de `.env`, y `MEDIA_*` van en `config.env`.
Si imprime `1`, **no la regeneres**: los secretos de webhooks ya cifrados dejarían de poder leerse.
Después añade el bucket (sustituye `NOMBRE_DEL_BUCKET` por la salida de `terraform output -raw media_bucket`):

```bash
sed -i '/^MEDIA_BUCKET=/d;/^MEDIA_PUBLIC_BASE_URL=/d' .env
echo "MEDIA_BUCKET=NOMBRE_DEL_BUCKET" >> .env
echo "MEDIA_PUBLIC_BASE_URL=https://cms.stuvvion.com/v2" >> .env
grep -E '^(MEDIA_BUCKET|MEDIA_PUBLIC_BASE_URL)=' .env
grep -c '^STUVGRAPH_ENCRYPTION_KEY=' .env
```

La última línea debe imprimir `1`.

### C. Archivos del servidor [Mac], luego [Servidor]

[Mac]:

```bash
cd ~/IdeaProjects/stuvvion-infra
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude '*.env'
```

[Servidor] (sigue como `ubuntu` en `/opt/stuvvion`):

```bash
cp docker-compose.yml docker-compose.yml.bak-$(date +%Y%m%d-%H%M)
cp config/nginx.conf config/nginx.conf.bak-$(date +%Y%m%d-%H%M)
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env'
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
chmod 750 scripts/*.sh
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

### D. Nueva versión de graph-api

Se publica con el tag de stuvgraph-api (el workflow despliega solo). Para forzarlo a mano [Servidor]:

```bash
/opt/stuvvion/scripts/deploy.sh graph-api <versión sin la v, p. ej. 0.2.0>
docker compose ps graph-api
docker compose logs --tail=80 graph-api | grep -Ei 'error|migrat|started'
```

Debe verse `Successfully applied 3 migrations` (V2 webhooks, V3 medios y V4 compatibilidad) y el contenedor `healthy`.

### E. Comprobación [Mac]

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/v2/api/v1/media
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/v2/api/v1/webhooks/events
```

Ambas deben devolver `401` (piden credencial): significa que las rutas existen. Un `503` en medios indica que
`MEDIA_BUCKET` no llegó al contenedor (`docker compose up -d --no-deps graph-api` tras corregir `.env`).

**Rollback:** `/opt/stuvvion/scripts/deploy.sh graph-api <tag-anterior>`. Las tablas nuevas no molestan a la versión
anterior. El bucket tiene `prevent_destroy`: Terraform no lo borra.

## Importar el contenido del CMS PHP a StuvGraph 2 [Servidor]

Requiere la versión de stuvgraph-api con el importador desplegada (sección anterior). Solo **lee** la base `stuvgraph`
del PHP y los archivos de `/opt/stuvvion/data/cms-storage`; el CMS PHP sigue funcionando igual. Se puede repetir las
veces que haga falta: actualiza lo ya importado en lugar de duplicarlo. No envía webhooks.

### 1. Respaldo de la base nueva

```bash
sudo -iu ubuntu
cd /opt/stuvvion
docker compose exec -T postgres pg_dump -U postgres -Fc stuvgraph_api > /opt/stuvvion/backups/stuvgraph_api-antes-import-$(date +%Y%m%d-%H%M).dump
ls -lh /opt/stuvvion/backups/ | tail -3
```

Si `/opt/stuvvion/backups` no existe, créalo antes con `mkdir -p /opt/stuvvion/backups`.

### 2. Simulacro (no escribe nada)

```bash
export LEGACY_DB_PASSWORD="$(grep '^CMS_DB_PASSWORD=' .env | tail -1 | cut -d= -f2-)"
docker compose --profile stuvgraph2 run --rm --no-deps -e STUVGRAPH_IMPORT_ENABLED=true -e IMPORT_DRY_RUN=true -e LEGACY_DB_PASSWORD -v /opt/stuvvion/data/cms-storage:/legacy-storage:ro graph-api 2>&1 | tee /tmp/import-simulacro.txt
sed -n '/INFORME DE IMPORTACIÓN/,$p' /tmp/import-simulacro.txt
```

El informe lista cada equipo con lo que encontró (`source`). Si un equipo aparece con `skipped` porque no está vinculado
a una organización de Management, busca su id:

```bash
docker compose exec -T postgres psql -U postgres -d management -c "SELECT id, slug, name FROM organizations.organization ORDER BY created_at;"
```

y en los pasos siguientes añade `-e IMPORT_DEFAULT_ORGANIZATION_ID=<id de la organización>` justo después de `-e LEGACY_DB_PASSWORD`.

### 3. Importación real

```bash
docker compose --profile stuvgraph2 run --rm --no-deps -e STUVGRAPH_IMPORT_ENABLED=true -e LEGACY_DB_PASSWORD -v /opt/stuvvion/data/cms-storage:/legacy-storage:ro graph-api 2>&1 | tee /tmp/import-real.txt
echo "Código de salida: ${PIPESTATUS[0]}"
sed -n '/INFORME DE IMPORTACIÓN/,$p' /tmp/import-real.txt
unset LEGACY_DB_PASSWORD
```

- `Código de salida: 0`: todo cuadra (`imported` igual a `source` en cada equipo).
- `Código de salida: 3`: se importó, pero hay diferencias o equipos omitidos. Envíame la parte del informe
  (`sed -n '/INFORME DE IMPORTACIÓN/,$p' /tmp/import-real.txt`): no contiene secretos, solo conteos y avisos.
- `Código de salida: 1`: falló antes de terminar; envíame `grep -iE 'error|exception' /tmp/import-real.txt | head -20`.

### 4. Comprobación [Mac]

Con una clave API del sitio (la misma que usa hoy contra el PHP) y un slug de un post que exista:

```bash
curl -s -H "Authorization: Bearer <tu clave cms_live_...>" https://cms.stuvvion.com/v2/api/v1/entries/post/<slug> | head -c 600; echo
```

Debe devolver el post con `values.title` y `values.sections`.

**Volver atrás:** la importación no toca el PHP. Para deshacerla en la base nueva:
`docker compose exec -T postgres pg_restore -U postgres -d stuvgraph_api --clean --if-exists < /opt/stuvvion/backups/<archivo del paso 1>`.

## Panel StuvGraph Studio (`stuvgraph-app`) · primer despliegue

Panel web KMP (mismo modelo que Manager) en `https://cms.stuvvion.com/studio/`. Habla con la API v2 en el mismo
origen (`/v2/api/...`) e inicia sesión en Management (`https://api.stuvvion.com/api/v1/tenant/auth/*`).
Requiere: este PR de stuvvion-infra fusionado y la versión de `stuvgraph-api` con `/api/v1/session`,
`/api/v1/projects` y `/api/v1/api-keys` desplegada. Orden: Terraform → GitHub → `.env` → archivos → tag.
El CMS PHP sigue sirviendo `cms.stuvvion.com/` sin cambios hasta el corte.

### P1. Terraform: repositorio ECR y confianza OIDC [Mac]

```bash
cd ~/IdeaProjects/stuvvion-infra && git checkout main && git pull
cd infra-terraform && open -e terraform.tfvars
```

Dentro de `github_repositories = { ... }` añade esta línea junto a las demás (no borres ninguna), guarda y cierra:

```hcl
  "stuvvion-corp/stuvgraph-app" = "1426186457"
```

Si en tu `terraform.tfvars` tienes `app_repositories = [...]` escrito a mano, añade también `"stuvgraph-app"` ahí.

```bash
terraform fmt -check && terraform validate && terraform plan -out=studio.tfplan
```

El plan debe terminar en `Plan: 2 to add, 2 to change, 0 to destroy`: se crean
`aws_ecr_repository.app["stuvgraph-app"]` y `aws_ecr_lifecycle_policy.app["stuvgraph-app"]`; cambian la política
de confianza de `aws_iam_role.github_deploy` (nuevo repositorio) y `aws_iam_role_policy.gh` (permiso de push al
nuevo repositorio ECR). Si aparece `destroy`, `must be replaced` o un cambio en
`aws_instance`, detente. Si cuadra:

```bash
terraform apply studio.tfplan
terraform output -raw github_deploy_role_arn
```

### P2. Variables del repositorio `stuvgraph-app` en GitHub [Mac]

Sustituye `<ARN del paso P1>` por lo que imprimió el último comando:

```bash
gh variable set AWS_DEPLOY_ROLE_ARN --repo stuvvion-corp/stuvgraph-app --body '<ARN del paso P1>'
gh variable set APP_INSTANCE_ID --repo stuvvion-corp/stuvgraph-app --body 'i-0d351ee8cdc505bdc'
gh variable list --repo stuvvion-corp/stuvgraph-app
```

### P3. `.env` del servidor: tag del panel y CORS de Management [Servidor]

```bash
sudo -iu ubuntu
cd /opt/stuvvion
if [ -f config.env ]; then F=config.env; else F=.env; fi; echo "$F"
cp "$F" "$F.bak-$(date +%Y%m%d-%H%M)"
grep -q '^STUVGRAPH_APP_TAG=' "$F" || echo 'STUVGRAPH_APP_TAG=0.0.0' >> "$F"
grep -E '^CORS_ALLOWED_ORIGINS=' "$F"
```

Si la última línea **no** contiene `https://cms.stuvvion.com`, añádelo al final de la lista (Management debe aceptar
el login que viene del panel):

```bash
sed -i '/^CORS_ALLOWED_ORIGINS=/{/https:\/\/cms\.stuvvion\.com/!s/$/,https:\/\/cms.stuvvion.com/}' "$F"
grep -E '^(CORS_ALLOWED_ORIGINS|STUVGRAPH_APP_TAG)=' "$F"
if [ "$F" = config.env ]; then ./scripts/render-env.sh; fi
```

### P4. Archivos del servidor [Mac], luego [Servidor]

[Mac]:

```bash
cd ~/IdeaProjects/stuvvion-infra
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude '*.env'
```

[Servidor] (como `ubuntu` en `/opt/stuvvion`):

```bash
cp docker-compose.yml docker-compose.yml.bak-$(date +%Y%m%d-%H%M)
cp config/nginx.conf config/nginx.conf.bak-$(date +%Y%m%d-%H%M)
cp scripts/deploy.sh scripts/deploy.sh.bak-$(date +%Y%m%d-%H%M)
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env'
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
chmod 750 scripts/*.sh
docker compose config --quiet && echo compose-ok
docker compose up -d --no-deps management-api
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

`up -d --no-deps management-api` recrea solo Management para que lea el CORS nuevo (corte de login de ~30 s).
Hasta que exista el contenedor del panel, `https://cms.stuvvion.com/studio/` responde `502`; el resto no cambia.

### P5. Primera versión del panel [Mac]

Con el PR de `stuvgraph-app` fusionado en `main`:

```bash
cd ~/IdeaProjects/stuvgraph-app && git checkout main && git pull
git tag v0.1.0 && git push origin v0.1.0
gh run watch --repo stuvvion-corp/stuvgraph-app "$(gh run list --repo stuvvion-corp/stuvgraph-app --workflow deploy.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
```

El workflow compila sharedLogic, pasa los tests, construye la web, publica `stuvvion/stuvgraph-app:0.1.0` en ECR y
ejecuta `deploy.sh stuvgraph-app 0.1.0` por SSM. Tras el primer despliegue sano, `deploy.sh` añade `stuvgraph2` a
`COMPOSE_PROFILES` (si no estaba ya por `graph-api`).

### P6. Comprobación [Mac]

```bash
curl -s -o /dev/null -w '%{http_code}\n' https://cms.stuvvion.com/studio/
curl -sI https://cms.stuvvion.com/studio/ | grep -i content-security-policy
curl -s -o /dev/null -w '%{http_code}\n' -X OPTIONS https://api.stuvvion.com/api/v1/tenant/auth/login -H 'Origin: https://cms.stuvvion.com' -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type'
```

Debe dar `200`, una cabecera CSP con `connect-src 'self' https://api.stuvvion.com ...` y `200` (CORS aceptado;
un `403` significa que el CORS de P3 no llegó a Management). Después abre `https://cms.stuvvion.com/studio/` e
inicia sesión con un usuario de tu organización.

**Rollback del panel** [Servidor]: `/opt/stuvvion/scripts/deploy.sh stuvgraph-app <tag-anterior>`, o para quitarlo
del todo `docker compose stop stuvgraph-app` (Nginx devuelve `502` solo en `/studio/`).
