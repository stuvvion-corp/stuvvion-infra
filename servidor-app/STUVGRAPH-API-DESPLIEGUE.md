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

## 4. Habilitar los modelos en Amazon Bedrock (consola, una sola vez)

1. Entra a la consola de AWS en la región **us-east-1 (N. Virginia)**.
2. Abre **Amazon Bedrock → Model catalog**.
3. Busca **Claude Sonnet 5.5** (Anthropic) y ábrelo. Si muestra el formulario de caso de uso de Anthropic
   (*Submit use case details*), complétalo y envíalo. Es una sola vez por cuenta.
4. Busca **Titan Text Embeddings V2** (Amazon) y comprueba que aparece como disponible.

Prueba **[Mac]** con tu usuario administrador (cuesta una fracción de centavo):

```bash
aws bedrock-runtime converse --region us-east-1 --model-id us.anthropic.claude-sonnet-5-5 --messages '[{"role":"user","content":[{"text":"Responde solo: ok"}]}]' --query 'output.message.content[0].text' --output text
```

Debe imprimir `ok`. Hazla con tu usuario administrador: la primera invocación de un modelo de Anthropic con un usuario
que tiene permisos de AWS Marketplace es la que deja el modelo habilitado para toda la cuenta; el rol del servidor no
tiene esos permisos a propósito. Si devuelve `AccessDeniedException` hablando de *model access* o *use case*, falta el punto 3.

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

**Importante (E-11):** el compose nuevo exige `GRAPH_TAG` y las contraseñas nuevas. Si copias primero el compose,
cualquier `docker compose` (incluido un despliegue de otro servicio) fallará hasta que existan. Por eso el `.env` va antes.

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

**No ejecutes todavía ningún `docker compose up` ni despliegues de otros servicios** hasta terminar el paso 7:
el compose ahora apunta a la imagen nueva de PostgreSQL y un `up` la reconstruiría y reiniciaría la base sin control.

## 7. PostgreSQL con pgvector [Servidor]

### 7.1 Construir la imagen (no corta el servicio)

```bash
cd /opt/stuvvion
docker compose build postgres
docker run --rm stuvvion/postgres-pgvector:17 sh -c 'ls /usr/local/share/postgresql/extension/vector.control && postgres --version'
```

Debe mostrar la ruta de `vector.control` y `postgres (PostgreSQL) 17.x`. Si la compilación falla, **detente**:
el servicio actual sigue intacto. Restaura el compose con `cp docker-compose.yml.bak-$D docker-compose.yml`
y envíame el error.

### 7.2 Recrear solo PostgreSQL (corte de ~30 s)

```bash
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
en el servidor por SSM. Tarda unos 10–15 min. El último paso debe imprimir `deployed graph-api 0.1.0`.
Si falla, **no reutilices el tag** (E-21): corrige y usa `v0.1.1`.

## 9. Publicar `/v2/` en Nginx [Servidor]

```bash
cd /opt/stuvvion
docker compose ps graph-api
docker compose logs --tail=80 graph-api | grep -iE 'error|exception|Started'
```

`graph-api` debe estar `(healthy)` y el log mostrar `Started StuvgraphApplication` sin `ERROR`.

Si Nginx **ya está corriendo** (`docker compose ps nginx` lo muestra `Up`), recárgalo sin corte:

```bash
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

Si Nginx **aún no está levantado** (no todos los backends tienen imagen todavía), no hagas nada más aquí:
cuando todos estén `healthy`, se levanta con `docker compose up -d nginx` como indica la sección 5 de
`documentation-deploy.md` (ahora también espera a `graph-api`).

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
  `cp docker-compose.yml.bak-<fecha> docker-compose.yml && docker compose up -d --no-deps postgres`.
  Los datos no se pierden (mismo volumen); `stuvgraph_api` quedaría sin poder usar la extensión.
- **Nginx no recarga:** `cp config/nginx.conf.bak-<fecha> config/nginx.conf && docker compose exec nginx nginx -s reload`.

## Fase 2 (dos nodos)

Cuando PostgreSQL pase al nodo DB (`docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`), `servidor-db/docker-compose.yml`
debe usar la misma imagen con pgvector (`servidor-app/postgres/Dockerfile`) y el `.env` del nodo DB debe incluir
`stuvgraph_api` en `BACKUP_DATABASES`. Ese cambio aún **no** está hecho en `servidor-db/`.
