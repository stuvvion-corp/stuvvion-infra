# STUVVION · Documentación de despliegue

Última revisión: 9 de diciembre de 2026.
Este documento describe cómo está montado el despliegue y cómo operarlo. Los errores que ya ocurrieron y su solución están en `Errors-implementation.md`.

Para saber el estado real en cualquier momento no confíes en este documento: corre `ops/estado.sh` (sección 12).

---

## 1. Arquitectura (fase 1: un solo nodo)

Un servidor EC2 `t4g.large` (ARM64, 8 GB, disco de 80 GB) en `us-east-1`, con IP elástica. Corre todo con Docker Compose:

- Nginx (puerta pública, TLS con Let's Encrypt)
- Backends: `management-api`, `commerce-api`, `cms` (+ `cms-queue`)
- Frontend `manager-web` (contenedor con Nginx que sirve el build de Vite)
- PostgreSQL 17, Redis ×2 y Uptime Kuma

No hay SSH. El acceso es por AWS Systems Manager (SSM) y los despliegues también van por SSM.

La fase 2 (nodo de base de datos separado) se activa con `enable_db_node = true` en Terraform. Sigue `MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`.

Datos fijos:

| Dato | Valor |
|---|---|
| Cuenta AWS | `360992044542` |
| Región | `us-east-1` |
| Instancia | `i-0d351ee8cdc505bdc` |
| IP elástica | `35.168.250.132` |
| Dominio | `stuvvion.com` (DNS en IONOS) |
| Registro ECR | `360992044542.dkr.ecr.us-east-1.amazonaws.com` |

## 2. Mapa de servicios

| Repo de GitHub | Imagen en ECR (`stuvvion/…`) | Servicio en compose | Host público | Puerto interno |
|---|---|---|---|---|
| `management` | `management-api` | `management-api` | `api.stuvvion.com` | 8080 |
| `stuvcommerce` | `stuvcommerce-api` | `commerce-api` | `shop.stuvvion.com` | 8081 (confirmado; falta ajustar compose y Nginx, E-27) |
| `stuvgraph-cms` | `stuvgraph-cms` | `cms` y `cms-queue` | `cms.stuvvion.com` | por definir (E-32) |
| `stuvgraph-api` (StuvGraph 2) | `stuvgraph-api` | `graph-api` | `cms.stuvvion.com/v2/` (convive con el CMS PHP) | 8080 |
| `stuvgraph-app` (StuvGraph Studio, panel KMP) | `stuvgraph-app` | `stuvgraph-app` | `studio.stuvvion.com/{tenant}` | 8080 |
| `manager` | `manager-web` | `manager-web` | `manager.stuvvion.com` | 8080 |
| `einvoicing` | `einvoicing-api` | aún no existe | — | — |
| `stuverp` | `stuverp-api` | aún no existe | — | — |
| `stuvvion-infra` | no genera imagen | — | — | — |

Fuera del servidor: el sitio público (`website`, apex y `www`) no está en este servidor. Su destino no está decidido. Las apps móviles (Android e iOS, dentro de los repos `manager` y `stuvgraph-app`) se publican en las tiendas y no usan este despliegue.

Cada servicio del compose tiene una variable de tag en `/opt/stuvvion/.env`: `MANAGEMENT_TAG`, `COMMERCE_TAG`, `CMS_TAG`, `GRAPH_TAG`, `STUVGRAPH_APP_TAG`, `MANAGER_WEB_TAG`. La actualiza `deploy.sh`. No se editan a mano.

## 3. Convenciones

- **Tags de release:** `vMAJOR.MINOR.PATCH` (por ejemplo `v1.0.3`). El workflow se dispara con `v*`.
- **Tag de imagen:** el mismo sin la `v` (`1.0.3`). Los tags de ECR son inmutables.
- **Un tag nunca se reutiliza ni se mueve.** Si un release falla, se arregla el código y se crea el siguiente tag.
- **Apps móviles:** usar tags `mobile-vX.Y.Z`. No coinciden con `v*`, así que no disparan el despliegue web ni asumen el rol de AWS.
- **Autenticación CI → AWS:** OIDC, sin claves. Rol `stuvvion-github-deploy`.
- **Secretos:** solo en `/opt/stuvvion/.env` (permisos 600). Nunca en git, en el chat ni en variables de GitHub.

## 4. Cómo se despliega un servicio

> **Desde el 23-dic-2026 se despliega a mano, sin Actions:** ver `docs/DESPLIEGUE_MANUAL.md`. Lo que sigue describe el flujo con Actions.

1. Empujas un tag `vX.Y.Z` en el repo del servicio.
2. GitHub Actions compila, construye la imagen `linux/arm64` y la sube a ECR.
3. El workflow envía por SSM `sudo -u ubuntu /opt/stuvvion/scripts/deploy.sh <servicio> <tag>`.
4. `deploy.sh` hace login en ECR, actualiza el tag en `.env`, descarga la imagen, levanta solo ese servicio y espera hasta 5 minutos a que quede `healthy`.
5. Si no queda sano, el script falla y el workflow queda en rojo.

El servicio que se pasa a `deploy.sh` debe estar en su lista: `management-api`, `commerce-api`, `cms`, `graph-api`, `stuvgraph-app`, `manager-web`. Un servicio nuevo se agrega ahí (sección 6).

## 5. Primer despliegue (orden)

Nginx no arranca hasta que los servicios de los que depende estén sanos: `management-api`, `commerce-api`, `cms` y `manager-web` (no de `graph-api` ni de `stuvgraph-app`, que son opcionales). Primer despliegue de `graph-api`: `servidor-app/STUVGRAPH-API-DESPLIEGUE.md`; del panel en `studio.stuvvion.com`: `servidor-app/STUDIO-DESPLIEGUE.md`. Por eso el orden es:

1. Infraestructura base arriba: PostgreSQL, Redis, Kuma (ya está).
2. Desplegar cada backend y `manager-web` con su tag.
3. Comprobar que los cuatro estén `healthy`: `docker compose ps`.
4. Levantar Nginx: `docker compose up -d nginx`.
5. Verificar con `curl -fsI` los cuatro hosts.

Antes de cualquier `docker compose up` manual en el servidor, hay que hacer login en ECR:

```bash
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin 360992044542.dkr.ecr.us-east-1.amazonaws.com
```

## 6. Agregar un servicio nuevo (checklist)

1. **ECR:** agregar el nombre de la imagen a `app_repositories` en `infra-terraform/variables.tf` y aplicar Terraform.
2. **Confianza OIDC:** agregar el repo con sus IDs (sección 7) y aplicar.
3. **Repo del servicio:** variables `AWS_DEPLOY_ROLE_ARN` y `APP_INSTANCE_ID`, ruleset de tags `v*`, workflow de release.
4. **Compose del servidor:** servicio con `image: ${ECR_REGISTRY}/stuvvion/<imagen>:${<VAR>_TAG:?}`, healthcheck y límite de memoria.
5. **`.env`:** variable de tag con un valor inicial no vacío (por ejemplo `0.0.0`).
6. **`deploy.sh`:** nuevo caso en el `case` con su variable de tag.
7. **Nginx:** `upstream` y bloque `server` si recibe tráfico, más `depends_on` si corresponde.
8. **DNS y certificado:** registro A en IONOS y `issue-cert.sh` (sección 9).
9. Validar el compose: `docker compose config --quiet`.

Docker Compose valida todo el archivo en cada comando. Una variable `${X:?}` sin valor en `.env` rompe cualquier `docker compose`, aunque no uses ese servicio.

## 7. Agregar un repo a la confianza OIDC

Los repos de la organización usan el sujeto OIDC inmutable de GitHub. El `sub` del token trae los IDs numéricos, no los nombres:

```
repo:stuvvion-corp@<ID_ORG>/<repo>@<ID_REPO>:ref:refs/tags/v*
```

Para agregar un repo:

```bash
gh api orgs/stuvvion-corp --jq .id
gh api repos/stuvvion-corp/<repo> --jq .id
```

En `infra-terraform/terraform.tfvars`:

```hcl
github_owner_id = "<ID_ORG>"
github_repositories = {
  "stuvvion-corp/<repo>" = "<ID_REPO>"
  # ...
}
```

Luego `terraform plan` (debe mostrar solo un cambio en la política del rol) y `terraform apply`. Los IDs protegen contra un repo borrado y recreado con el mismo nombre.

Si el job falla con `Not authorized to perform sts:AssumeRoleWithWebIdentity`, el `sub` real no coincide con la política. Se puede imprimir el token real en un paso de depuración del workflow (ver `Errors-implementation.md`, E-19).

## 8. Operar el servidor

Entrar y trabajar como `ubuntu`:

```bash
aws ssm start-session --target i-0d351ee8cdc505bdc --region us-east-1
sudo -iu ubuntu
cd /opt/stuvvion
```

Comandos habituales:

```bash
docker compose ps
docker compose logs <servicio> --tail=100
docker compose up -d <servicio>
docker stats --no-stream
```

Sincronizar archivos de `servidor-app/` desde el repo de infra:

```bash
# En tu Mac, desde la raíz del repo de infra
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1

# En el servidor, como ubuntu, desde /opt/stuvvion
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf
chmod 750 scripts/*.sh
docker compose config --quiet && echo "compose OK"
```

Notas: `aws s3 cp` no borra archivos que ya no existen en el bucket ni conserva permisos de ejecución, y el `nginx.conf` del bucket trae el dominio como placeholder. El `.env` real nunca se sube al bucket.

## 9. DNS y certificados

- DNS en IONOS. Para verificar un registro nuevo hay que consultar el servidor autoritativo y también un resolver público:

  ```bash
  dig +short A <host>.stuvvion.com @ns1090.ui-dns.biz
  dig +short A <host>.stuvvion.com @1.1.1.1
  ```

- No debe existir ningún registro AAAA para los hosts del servidor: el servidor no tiene IPv6 y Let's Encrypt lo usaría.
- Un solo certificado cubre `api`, `shop`, `cms` y `manager`, con nombre `stuvvion.com`. Para ampliarlo, el host nuevo debe resolver a la IP del servidor y se vuelve a correr:

  ```bash
  sudo bash /opt/stuvvion/scripts/issue-cert.sh stuvvion.com ops@stuvvion.com
  sudo openssl x509 -in /etc/letsencrypt/live/stuvvion.com/fullchain.pem -noout -enddate -ext subjectAltName
  ```

- El script detiene Nginx durante la emisión. Si al final no puede levantarlo porque las imágenes no existen, el error es esperado; el certificado ya está emitido.
- Renovación automática con `certbot.timer`. Prueba: `sudo certbot renew --dry-run`.

## 10. Backups y restauración

- Cron diario a las 02:00 UTC, como `ubuntu`: `/opt/stuvvion/scripts/backup-db.sh`.
- Destino: `s3://stuvvion-db-backups-prod/db/single/<base>-<fecha>.sql.gz`.
- Bases: `management`, `stuvcommerce`, `stuvgraph` (variable `BACKUP_DATABASES` en `.env`).
- Retención: 30 días en el bucket (regla de ciclo de vida).
- Backup manual: `/opt/stuvvion/scripts/backup-db.sh`
- Restauración de prueba (siempre sobre una base temporal `restore_check`, nunca sobre una base en uso):

  ```bash
  aws s3 ls s3://stuvvion-db-backups-prod/db/single/ --region us-east-1
  /opt/stuvvion/scripts/restore-db.sh db/single/<archivo>.sql.gz
  ```

  Debe terminar con `restore OK`. Mientras las apps no hayan corrido migraciones, el conteo de tablas es 0.

## 11. Rollback

```bash
sudo -u ubuntu /opt/stuvvion/scripts/deploy.sh <servicio> <tag-anterior>
```

Sirve mientras la imagen anterior siga en ECR (se conservan las últimas 15). No se repara un release malo reutilizando su tag.

## 12. Validar el estado

**Desde tu Mac** (solo lectura): `bash ops/estado.sh`. Revisa instancia, DNS, formato de la confianza OIDC, imágenes en ECR y, por repo, variables, workflows y últimos runs.

**En el servidor:**

```bash
cd /opt/stuvvion
docker compose ps --format 'table {{.Service}}\t{{.Status}}'
grep -E '^(MANAGEMENT_TAG|COMMERCE_TAG|CMS_TAG|MANAGER_WEB_TAG)=' .env
sudo openssl x509 -in /etc/letsencrypt/live/stuvvion.com/fullchain.pem -noout -enddate
aws s3 ls s3://stuvvion-db-backups-prod/db/single/ --region us-east-1 | tail -3
free -h | head -2; df -h / | tail -1
```

Lectura: un `*_TAG` distinto del valor de ejemplo (`0.0.0` o `1.0.0` del `.env.example`) significa que ese servicio ya se desplegó; debe coincidir con un tag que exista en ECR.

## 13. Antes de empujar un tag de backend (checklist)

1. Las pruebas pasan en local, igual que en CI (por ejemplo `./gradlew --no-daemon clean test integrationTest`).
2. La imagen construye en local: `docker build --platform linux/arm64 -t <nombre>:test .`
3. `main` está limpio y publicado: `git status --short` vacío.
4. El ruleset de tags `v*` está activo en el repo.
5. Las dos variables de GitHub existen (`gh variable list --repo stuvvion-corp/<repo>`).
6. El tag es nuevo.

## 14. Pendientes conocidos (a 9-dic-2026)

Esto es una instantánea; `ops/estado.sh` manda.

- Backends sin imagen en ECR: `management`, `stuvcommerce`, `stuvgraph-cms`. Nginx no arranca hasta que existan.
- `stuvcommerce` no tiene workflow y su puerto (8081) no coincide con el compose (E-27). `stuvgraph-cms` tiene otra arquitectura (dos imágenes `app` y `web`, despliegue por SSH a otro host) y hay que rediseñar su servicio en el compose (E-32).
- `management`: la suite completa pasa en local con todas las correcciones; falta corregir el build Docker (E-31), commitear y empujar el tag.
- Verificar que el estado de Terraform esté en S3 y no solo local.
- Confirmar el ruleset de tags `v*` en todos los repos.
- Uptime Kuma sin monitores, suscripción de Budgets sin confirmar y Savings Plan sin comprar (verificar cada uno).
- Documentación `servidor-app/README-servidor-app.md` y `ci-cd/README-ci-cd.md` por actualizar.
- Variables de entorno que exige `management` y que el compose del servidor no define (ver `Errors-implementation.md`, E-24).

## 15. Hábitos que evitan errores

- Cada comando tiene un lugar: tu Mac (git, gh, terraform, docker build) o el servidor (docker compose, deploy.sh). `gh` y los repos no existen en el servidor.
- Reproduce CI antes de empujar: `npm ci` (no `npm install`) y los mismos scripts que corre el workflow.
- Un `OK` solo vale si viene de un comando que se encadena con `&&` y que parte de un estado limpio (`rm -rf dist`).
- Cuando algo falla en CI, lee el log (`gh run view <id> --log-failed`) antes de cambiar nada.
