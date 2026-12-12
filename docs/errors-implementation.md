# STUVVION · Errores de implementación

Registro de los errores que ya ocurrieron, con su causa, solución y cómo evitarlos. Sirve para diagnosticar rápido y para no repetir el error.

Última revisión: 9 de diciembre de 2026.

Cómo se usa:

- Busca el síntoma (el mensaje o el comportamiento) en el índice.
- Cada entrada indica el **estado**: *Resuelto*, *Procedimiento* (regla para no repetirlo), *Pendiente*, *Hipótesis* (explicación razonada, sin confirmar) o *Por verificar*.
- Al agregar uno nuevo: síntoma exacto, causa confirmada (o marcada como hipótesis), solución y prevención. Numera con el siguiente `E-xx`.

## Índice

| ID | Síntoma | Estado |
|---|---|---|
| E-01 | Confianza OIDC abierta a cualquier rama/evento (`repo:…:*`) | Resuelto |
| E-02 | Restricción a `refs/heads/main` incompatible con deploy por tag | Resuelto |
| E-03 | Nombres de ECR distintos a los del compose y workflows | Resuelto |
| E-04 | `ssm:SendCommand` sobre todas las instancias de la cuenta | Resuelto |
| E-05 | DNS sin registros y AAAA que no existía | Resuelto |
| E-06 | Post-hook de certbot falla al levantar Nginx | Procedimiento |
| E-07 | `ECR_REGISTRY` con el ID de cuenta de ejemplo | Resuelto |
| E-08 | Backup: `Permission denied` al ejecutar el script | Resuelto |
| E-09 | Backup: bucket, `NODE_NAME` y bases con valores de ejemplo | Resuelto |
| E-10 | Archivos obsoletos y sin permisos tras `aws s3 cp` | Procedimiento |
| E-11 | `docker compose` falla por variables `${VAR:?}` | Procedimiento |
| E-12 | `no basic auth credentials` / imagen inexistente al levantar | Procedimiento |
| E-13 | Comandos corridos en la máquina equivocada | Procedimiento |
| E-14 | Build del manager hecho solo en `webApp` | Resuelto |
| E-15 | Sin `package-lock.json`; `dist` versionado en git | Resuelto |
| E-16 | `tsc`: variable sin uso y `Array.at` en ES2020 | Resuelto |
| E-17 | `baseUrl` / `ignoreDeprecations`: TypeScript distinto en local y CI | Resuelto |
| E-18 | `BUILD OK` falso por `dist` antiguo | Procedimiento |
| E-19 | `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Resuelto |
| E-20 | `Could not load credentials from any providers` | Resuelto |
| E-21 | Tag ya existe / reutilizar un tag fallido | Procedimiento |
| E-22 | `management`: `NoSqlInjectionRiskTest` | Resuelto en local, sin commit |
| E-23 | `management`: `CaffeineReactiveCacheTest` solo falla en CI | Corrección aplicada en local; falta ver CI |
| E-24 | Variables de entorno de `management` que el compose no define | Pendiente |
| E-25 | Build de Gradle bajo QEMU al construir `arm64` | Aplicado; la validación destapó E-31 |
| E-26 | Workflow `ci` de `management`: gitleaks sin licencia y build Docker en rojo | Pendiente |
| E-27 | `stuvcommerce` escucha en 8081 y el compose usa 8080 | Confirmado; falta aplicar |
| E-28 | Memoria de `management-api` (640M) insuficiente | Pendiente |
| E-29 | zsh con `*` sin comillas; `ssm-user` sin permisos de Docker | Procedimiento |
| E-30 | Ruta local inexistente y salida duplicada de un `cd` fallido | Procedimiento |
| E-31 | Docker build: `For input string: "jdk-25.0.5.1+2"` en `build.gradle.kts` | Causa probable; corrección pendiente de validar |
| E-32 | `stuvgraph-cms` tiene otra arquitectura de despliegue | Pendiente de diseño |

---

## Infraestructura y seguridad

### E-01 · Confianza OIDC abierta a cualquier rama o evento
- **Síntoma:** el `plan` mostraba `repo:<org>/<repo>:*` en la política de confianza del rol de despliegue.
- **Causa:** el comodín permite que cualquier workflow de esos repos, desde cualquier rama, tag o evento, asuma el rol (push a ECR, SSM sobre la instancia). Un repo borrado y recreado con el mismo nombre heredaría el acceso.
- **Solución:** limitar a tags `v*` (`ref:refs/tags/v*`) y usar el sujeto inmutable con IDs (E-19).
- **Prevención:** revisar siempre `grep -B6 'token.actions.githubusercontent.com:sub'` en el plan antes de aplicar. Ruleset de tags `v*` en cada repo para que solo admins o maintainers puedan crear tags: quien pueda crear un tag puede disparar un despliegue con el código de cualquier commit.

### E-02 · `refs/heads/main` incompatible con deploy por tag
- **Síntoma (evitado antes de aplicar):** habría bloqueado todos los despliegues.
- **Causa:** los workflows se disparan con `push: tags: v*`; el `ref` del token es `refs/tags/vX.Y.Z`, no `refs/heads/main`.
- **Solución:** `ref:refs/tags/v*`.
- **Prevención:** antes de cambiar una condición de confianza, leer el `on:` de los workflows reales.

### E-03 · Nombres de repositorio ECR distintos a los de compose y workflows
- **Síntoma:** habría fallado el primer `docker push`.
- **Causa:** Terraform creaba `stuvvion/management` y `stuvvion/stuvcommerce`; el compose y los workflows usan `management-api` y `stuvcommerce-api`.
- **Solución:** `app_repositories` en `variables.tf` con los nombres exactos.
- **Prevención:** el nombre de la imagen es el mismo en tres sitios (ECR, compose, `IMAGE` del workflow). Comprobarlo al agregar un servicio.

### E-04 · `ssm:SendCommand` sobre todas las instancias
- **Síntoma:** en el plan, el recurso era `arn:aws:ec2:*:<cuenta>:instance/*`.
- **Causa:** permiso demasiado amplio para el rol de CI.
- **Solución:** limitar al ARN de la instancia (`aws_instance.app.arn`) y al documento `AWS-RunShellScript` de `us-east-1`.
- **Prevención:** los permisos del rol de CI se escriben con el recurso concreto.

---

## DNS, certificados y red

### E-05 · DNS sin registros y un AAAA que no existía
- **Síntoma:** `getent` devolvía una IPv6 para `shop`; `dig` contra resolvers públicos no devolvía nada.
- **Causa:** los registros no existían. El AAAA venía de la caché del resolver local, no de la zona. Terraform no crea los registros DNS; solo los muestra en un output.
- **Solución:** crear registros **A** (`api`, `shop`, `cms`, `manager`, `studio`) hacia la IP elástica en IONOS. Sin AAAA.
- **Prevención:** verificar contra el servidor autoritativo (`dig +short A <host> @ns1090.ui-dns.biz`) y contra `@1.1.1.1`. No fiarse de `getent`.

### E-06 · Post-hook de certbot falla al levantar Nginx
- **Síntoma:** `Hook 'post-hook' reported error code 1` con `no basic auth credentials` o `manifest unknown`, pero `Successfully received certificate`.
- **Causa:** el script emite el certificado y luego ejecuta `docker compose up -d nginx`. Nginx depende de que los backends estén sanos, y sus imágenes todavía no existían o no había login a ECR.
- **Solución:** nada que corregir: el certificado ya quedó emitido. Verificar con `ls /etc/letsencrypt/live/stuvvion.com/` y `openssl x509 … -ext subjectAltName`.
- **Prevención:** esperarlo mientras los servicios no estén desplegados. Nginx se levanta al final.

---

## Servidor y configuración

### E-07 · `ECR_REGISTRY` con el ID de cuenta de ejemplo
- **Síntoma:** los `pull` iban a `123456789012.dkr.ecr…`.
- **Causa:** el `.env` se creó desde `.env.example` y quedó el valor de ejemplo.
- **Solución:** `ECR_REGISTRY=360992044542.dkr.ecr.us-east-1.amazonaws.com`.
- **Prevención:** `grep -c 'CHANGE\|your-domain\|123456789012' .env` debe dar 0.

### E-08 · Backup: `Permission denied`
- **Síntoma:** `sudo: unable to execute /opt/stuvvion/scripts/backup-db.sh: Permission denied`.
- **Causa:** `install -m 750` dejó el script como `root:root`; el cron corre como `ubuntu`. Cada noche habría fallado en silencio.
- **Solución:** `sudo install -m 750 -o ubuntu -g ubuntu …`. Corregir también `install-backup-cron.sh` en el repo (`-o ubuntu -g ubuntu`).
- **Prevención:** después de instalar un script de cron, ejecutarlo a mano como el usuario del cron.

### E-09 · Backup con valores de ejemplo
- **Síntoma:** `NoSuchBucket … stuvvion-db-backups-CHANGE-ME`, ruta `db/db/`, y bases inexistentes en `BACKUP_DATABASES`.
- **Causa:** `BACKUP_BUCKET`, `NODE_NAME` y `BACKUP_DATABASES` se quedaron con los valores del ejemplo.
- **Solución:** `BACKUP_BUCKET=stuvvion-db-backups-prod`, `NODE_NAME=single`, `BACKUP_DATABASES="management stuvcommerce stuvgraph"` (las únicas bases que crea el init de PostgreSQL). Ajustar `.env.example` del repo.
- **Prevención:** correr el backup a mano y listar `s3://…/db/single/` tras cada cambio.

### E-10 · Archivos obsoletos y sin permisos tras `aws s3 cp`
- **Síntoma:** `deploy-static.sh` seguía en el servidor; los scripts no se podían ejecutar; `nginx.conf` traía `your-domain.com`.
- **Causa:** `aws s3 cp --recursive` no borra lo que ya no existe en el bucket, no conserva permisos de ejecución, y el repo guarda el dominio como placeholder.
- **Solución:** `aws s3 sync … --delete` al subir; en el servidor `chmod 750 scripts/*.sh` y `sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf`.
- **Prevención:** usar el procedimiento de sincronización de `documentation-deploy.md` (sección 8).

### E-11 · `docker compose` falla por variables `${VAR:?}`
- **Síntoma:** `required variable … is missing`, incluso al levantar solo unos servicios.
- **Causa:** Compose interpola y valida el archivo completo en cada comando.
- **Solución:** toda variable `${X:?}` necesita un valor no vacío en `.env`, aunque el servicio aún no se use (por ejemplo tags `0.0.0`, y `false` para Stripe/Nuvei que no se usan).
- **Prevención:** `docker compose config --quiet && echo "compose OK"` tras tocar `.env` o el compose.

### E-12 · `no basic auth credentials` o `manifest unknown`
- **Síntoma:** `docker compose up` falla al descargar imágenes de ECR.
- **Causa:** (a) no hay login a ECR en ese usuario; (b) la imagen con ese tag no existe todavía.
- **Solución:** `aws ecr get-login-password … | docker login …` y comprobar con `aws ecr describe-images --repository-name stuvvion/<imagen>`.
- **Prevención:** `deploy.sh` ya hace el login; para comandos manuales, hacerlo antes.

### E-13 · Comandos en la máquina equivocada
- **Síntoma:** `gh: command not found`, `fatal: not a git repository`, `no such file: Dockerfile` en el servidor.
- **Causa:** `gh`, los repos, `terraform` y `docker build` son de tu Mac; `docker compose` y `deploy.sh` son del servidor.
- **Solución:** identificar el lugar antes de pegar un bloque.
- **Prevención:** el servidor no tiene el código fuente ni `gh`.

### E-29 · zsh y permisos de Docker
- **Síntoma:** `zsh: no matches found: --include=*.ts`; `permission denied … docker.sock` como `ssm-user`.
- **Causa:** zsh expande los `*` sin comillas; `ssm-user` no está en el grupo `docker`.
- **Solución:** poner los patrones entre comillas (`--include='*.ts'`); trabajar como `ubuntu` (`sudo -iu ubuntu`).
- **Prevención:** todo el trabajo en el servidor se hace como `ubuntu`.

### E-30 · Ruta local inexistente y salida duplicada
- **Síntoma:** `cd: no such file or directory` seguido de un `Dockerfile` repetido.
- **Causa:** el `cd` falló, el comando siguiente se ejecutó en el directorio anterior y mostró otro repo.
- **Solución:** localizar el repo real (`ls ~/IdeaProjects`) o leerlo remoto con `gh api repos/<org>/<repo>/contents/<ruta> --jq .content | base64 -d`.
- **Prevención:** encadenar `cd … &&` y no interpretar una salida cuyo `cd` falló.

---

## Frontend `manager` (KMP + Vite)

El build web se ejecuta **siempre desde la raíz del repo**. El `package.json` raíz define los workspaces y los scripts:

```
build:shared  → ./gradlew :sharedLogic:jsBrowserDevelopmentLibraryDistribution
build         → npm run build:shared && npm run build -w webApp
```

Orden: Gradle compila `sharedLogic` a JS, `npm ci` instala los workspaces y Vite construye `webApp`. El Dockerfile solo empaqueta `webApp/dist` en Nginx; no compila nada.

### E-14 · Build hecho solo en `webApp`
- **Síntoma:** propuestas de Dockerfile y de workflow que construían dentro de `webApp`.
- **Causa:** se trató `webApp` como proyecto independiente; depende de `sharedLogic` (Gradle).
- **Solución:** el workflow compila en la raíz (Gradle → `npm ci` → `npm run build`) y el Dockerfile copia `webApp/dist`.
- **Prevención:** reproducir el build tal como lo definen los scripts de la raíz.

### E-15 · Sin lockfile y `dist` versionado
- **Síntoma:** `"/webApp/package-lock.json": not found`; `git status` mostraba archivos de `webApp/dist`.
- **Causa:** el lockfile de npm vive en la raíz (workspaces) y `dist` es un artefacto de build que no debía estar en git.
- **Solución:** commitear `package-lock.json` de la raíz; `webApp/dist/` en `.gitignore` y `git rm -r --cached webApp/dist`.
- **Prevención:** CI usa `npm ci`, que exige lockfile.

### E-16 · Errores de `tsc` en CI
- **Síntoma:** `TS6133: 'DAY' is declared but its value is never read` y `TS2550: Property 'at' does not exist` (target ES2020).
- **Causa:** errores reales del código, ocultos porque el desarrollo usa `vite` (no ejecuta `tsc`) y el build de producción sí (`tsc && vite build`).
- **Solución:** quitar la constante sin uso y reemplazar `.at(-1)` por `.slice(-1)[0]`.
- **Prevención:** correr `npm run build` completo antes de un tag, no solo `npm start`.

### E-17 · `baseUrl` / `ignoreDeprecations`: TypeScript distinto en local y CI
- **Síntoma:** local `TS5101: baseUrl is deprecated`; CI `TS5103: Invalid value for '--ignoreDeprecations'`.
- **Causa:** `webApp/package.json` pide `typescript ^5` y el lockfile de la raíz tenía `6.0.3`. El `node_modules` local usaba TypeScript 6; CI usa el de `webApp` (5.x). El arreglo `ignoreDeprecations: "6.0"` es válido solo en TS 6, así que arreglaba local y rompía CI.
- **Solución:** volver al `tsconfig.json` original, sin `ignoreDeprecations`.
- **Prevención:** reproducir CI con `rm -rf node_modules webApp/node_modules webApp/dist && npm ci && npm exec -w webApp -- tsc -v && npm run build`.

### E-18 · `BUILD OK` falso
- **Síntoma:** `test -f webApp/dist/index.html && echo "BUILD OK"` imprimía OK tras un build fallido.
- **Causa:** el `test` corrió en otra línea y `dist` ya existía de un build anterior.
- **Solución:** `rm -rf webApp/dist` antes y encadenar con `&&`.
- **Prevención:** una verificación que parte de un estado sucio no prueba nada.

---

## GitHub Actions y OIDC

### E-19 · `Not authorized to perform sts:AssumeRoleWithWebIdentity`
- **Síntoma:** el job `configure-aws-credentials` reintenta varias veces y termina con ese error, aunque el rol está bien escrito.
- **Causa:** la organización usa el sujeto inmutable de GitHub (`use_immutable_subject: true`). El `sub` del token es `repo:<org>@<ID_ORG>/<repo>@<ID_REPO>:ref:refs/tags/vX`, y la política de confianza tenía los nombres.
- **Solución:** `github_repositories` pasó a ser un mapa `repo => ID` y se añadió `github_owner_id`; la política usa `repo:<org>@<ID_ORG>/<repo>@<ID_REPO>:ref:refs/tags/v*`. Procedimiento completo en `documentation-deploy.md`, sección 7.
- **Diagnóstico:** `gh api repos/<org>/<repo>/actions/oidc/customization/sub` muestra `sub_claim_prefix`. Si hay dudas, imprimir el token real en un paso del workflow (`ACTIONS_ID_TOKEN_REQUEST_URL` + `audience=sts.amazonaws.com`, decodificar el payload) y comparar el `sub`.
- **Prevención:** al crear un repo nuevo, obtener sus IDs y agregarlos al mapa antes del primer tag.

### E-20 · `Could not load credentials from any providers`
- **Síntoma:** el job falla en `configure-aws-credentials` sin llegar a asumir ningún rol.
- **Causa:** `AWS_DEPLOY_ROLE_ARN` vacío porque el repo no tenía las variables.
- **Solución:** `gh variable set AWS_DEPLOY_ROLE_ARN …` y `gh variable set APP_INSTANCE_ID …` en cada repo.
- **Prevención:** `gh variable list --repo <org>/<repo>` en el checklist de un repo nuevo.

### E-21 · Tag ya existe o reutilizar un tag fallido
- **Síntoma:** `fatal: tag 'v1.0.1' already exists`.
- **Causa:** el tag ya estaba asociado a un run (fallido). Las imágenes de ECR son inmutables y el ruleset de tags busca que cada versión sea única.
- **Solución:** corregir el código y crear el siguiente tag (`v1.0.2`, `v1.0.3`…). Un `gh run rerun --failed` reutiliza el workflow del tag original y solo sirve cuando el fallo es de configuración (variables, IAM), no de código.
- **Prevención:** no mover ni borrar tags publicados.

---

## Backend `management` (Spring Boot / Kotlin)

### E-22 · `NoSqlInjectionRiskTest`
- **Síntoma:** `expected: <[]> but was: <[R2dbcMetricsReader.kt: sql]>`; el release `v1.0.0` falló en las pruebas, antes de construir ninguna imagen.
- **Causa:** el test marca toda llamada a `.sql(...)` cuyo argumento no sea literal o constante. `R2dbcMetricsReader.counts(sql: String)` pasa un parámetro; sus dos llamadas pasan literales.
- **Solución:** agregar `"R2dbcMetricsReader.kt: sql"` a `reviewedCalls`, tras comprobar que **todas** las llamadas a `counts(...)` usan literales. No se salta ni se borra el test.
- **Prevención:** si una consulta empieza a recibir un valor que viene del usuario, parametrizar con `bind`, no ampliar la lista.
- **Estado:** cambio hecho en local, sin commit.

### E-23 · `CaffeineReactiveCacheTest > does not cache absence` solo falla en CI
- **Síntoma:** pasa en local; en CI falla con `AssertionFailedError` y `WARNING: loader returned null`.
- **Hipótesis (no confirmada):** `getOrLoad` espera el futuro y el callback de Caffeine que elimina el futuro fallido corre en otro hilo. Si la segunda llamada llega antes, se sirve la ausencia como si estuviera en caché y `loads` queda en 1. En el runner de CI, con pocos núcleos, ocurre con más facilidad.
- **Corrección propuesta:** capturar el futuro y, en el `catch`, `cache.asMap().remove(key, future)` antes de devolver `null`.
- **Para confirmar:** el workflow imprime el detalle de fallas (`grep -rh -A8 '<failure' build/test-results/*/*.xml`). Si el mensaje es `expected: <2> but was: <1>`, la hipótesis se confirma.
- **Estado:** la corrección está aplicada en local y la suite completa pasa (`SUITE OK`, unos 9 minutos). Falta confirmarlo en CI.

### E-24 · Variables de entorno que el compose del servidor no define
- **Diferencias detectadas** entre `docker-compose.prod.yml` del repo y el servicio `management-api` del servidor: `SMTP_USER` frente a `SMTP_USERNAME`, `BOOTSTRAP_ADMIN_EMAIL` y `BOOTSTRAP_ADMIN_PASSWORD` (el servidor solo define `MANAGEMENT_SUPERADMIN_EMAIL`), `CUSTOMER_PORTAL_URL` (obligatoria en el prod del repo), `TENANT_MAIL_FROM` y `TENANT_LAUNCH_*_URL`, y `stop_grace_period: 40s`.
- **Riesgo:** correos de MFA e invitaciones que no autentican, nadie puede entrar al `manager` por falta de admin inicial, enlaces a `localhost` en los correos, o la app no llega a `healthy`.
- **Para confirmar** (en el repo `management`): `grep -rhoE '\$\{[A-Z0-9_]+(:[^}]*)?\}' src/main/resources/application*.y*ml | sort -u`. Cada variable sin `:valor` es obligatoria.
- **Estado:** pendiente de contrastar y ajustar el compose.

### E-25 · Build de Gradle bajo QEMU
- **Riesgo:** al construir `linux/arm64` en un runner amd64, la etapa de build (JDK + Gradle + Kotlin) se emula, y es muy lenta o puede colgarse.
- **Solución:** `FROM --platform=$BUILDPLATFORM eclipse-temurin:${JAVA_VERSION}-jdk AS build`. El `bootJar` es bytecode, independiente de la arquitectura; solo la etapa final se emula.
- **Validación pendiente:** `docker build --platform linux/arm64 --build-arg JAVA_VERSION=25 -t management:test .` en local.
- **Estado:** aplicado en local, sin commit. Al validarlo con `docker build` apareció E-31.

### E-26 · Workflow `ci` de `management`
- **Síntoma:** runs en `main` en rojo. `secrets-scan`: `missing gitleaks license… GITLEAKS_LICENSE`. `docker`: `BUILD FAILED` dentro del build de la imagen (el log muestra solo esa línea).
- **Causa:** (a) `gitleaks-action` exige licencia en repos de organización; (b) el build Docker falla dentro de Gradle. Muy probablemente es E-31 (hipótesis: el run es antiguo y su log solo muestra `BUILD FAILED`).
- **Pendiente:** guardar `GITLEAKS_LICENSE` como secreto o ejecutar el CLI de gitleaks directamente; y reproducir el build Docker en local para ver el error real. Ninguno bloquea el workflow `release`.

### E-28 · Memoria de `management-api`
- **Riesgo:** el compose del servidor limita el servicio a 640M con `MaxRAMPercentage=70` y `SerialGC`; los compose de producción del propio repo usan 1 GB y 1,5 GB. Si el contenedor muere por falta de memoria, `deploy.sh` espera el health check y falla.
- **Propuesta:** `memory: 1024M`, `reservations: 512M`, `MaxRAMPercentage=60`. Aplicar también en `servidor-app/docker-compose.yml` del repo.
- **Validación:** `docker stats --no-stream` tras el primer despliegue.
- **Estado:** propuesto.

---

## Backend `stuvcommerce`

### E-27 · Puerto 8081 frente a 8080
- **Observación:** su `Dockerfile` hace `EXPOSE 8081` y su `HEALTHCHECK` consulta `localhost:8081`. El compose del servidor usa `127.0.0.1:8080` en el healthcheck y Nginx apunta a `commerce-api:8080`.
- **Riesgo:** el servicio nunca llega a `healthy` y `deploy.sh` agota los 5 minutos.
- **Para confirmar:** `grep -rn "server.port\|SERVER_PORT\|8081" src/main/resources`.
- **Si se confirma:** healthcheck del compose a `8081` y `upstream commerce { server commerce-api:8081; … }` en `nginx.conf`.
- **Confirmado:** `src/main/resources/application.properties` tiene `server.port=${PORT:8081}`: la app escucha en 8081 salvo que se defina `PORT`.
- **Estado:** confirmado; falta aplicar el cambio en el compose y en `nginx.conf` (repo y servidor).

---

## Docker build de los backends Spring

### E-31 · `For input string: "jdk-25.0.5.1+2"` dentro del build de Docker
- **Síntoma:** `docker build` falla en la etapa de Gradle con `Build file '/src/build.gradle.kts' line: 13 … For input string: "jdk-25.0.5.1+2"`. En local, `./gradlew … integrationTest` pasa.
- **Causa probable (con evidencia, sin confirmar del todo):** las imágenes `eclipse-temurin` definen la variable de entorno `JAVA_VERSION` con un valor como `jdk-25.0.5.1+2`. El `build.gradle.kts` parece leer una variable llamada `JAVA_VERSION` esperando un número, y en tu Mac no existe. El `ARG JAVA_VERSION=25` del Dockerfile solo elige la etiqueta de la imagen base; no llega al entorno de la etapa.
- **Para confirmar:**
  ```bash
  docker run --rm eclipse-temurin:25-jdk printenv JAVA_VERSION
  sed -n 10,16p build.gradle.kts
  ```
  Debe imprimir `jdk-25…` y mostrar la línea que convierte `JAVA_VERSION` a número.
- **Solución:** en la etapa de build, justo después del `FROM`, redefinir la variable con el valor numérico:
  ```dockerfile
  FROM --platform=$BUILDPLATFORM eclipse-temurin:${JAVA_VERSION}-jdk AS build
  ARG JAVA_VERSION
  ENV JAVA_VERSION=${JAVA_VERSION}
  ```
- **Prevención:** construir la imagen en local (`docker build --platform linux/arm64 …`) antes de empujar un tag. Esto explicaría también el `docker … BUILD FAILED` del workflow `ci` (E-26). Aplica igual a `stuvcommerce`, cuyo Dockerfile es el mismo.
- **Estado:** pendiente de validar con un build completo.

## Backend `stuvgraph-cms` (Laravel)

### E-32 · Otra arquitectura de despliegue
- **Observación (leído del repo):**
  - El `Dockerfile` tiene dos destinos: `app` (PHP-FPM, que también sirve de worker y scheduler) y `web` (`nginx-unprivileged` en el puerto 8080, con los archivos estáticos).
  - El workflow `deploy` se dispara con `workflow_run` tras `tests` en `main`, publica `ghcr.io/<repo>-app` y `-web`, sube archivos por SCP y despliega por SSH a `/opt/stuvgraph` con `compose.prod.yaml` y Caddy. Usa los secretos `DEPLOY_HOST`, `DEPLOY_USER` y `DEPLOY_SSH_KEY`.
- **Por qué no encaja con este servidor:** aquí no hay SSH ni Caddy, las imágenes van a ECR, el despliegue se dispara por tag y el compose espera una sola imagen `cms` que responda HTTP en 8080 (`curl /up`). La imagen `app` solo habla FastCGI, así que el healthcheck actual fallaría.
- **Dirección probable (sin implementar):** dos servicios (`cms-app` y `cms-web`) más el worker, imágenes `stuvgraph-cms-app` y `stuvgraph-cms-web` en ECR, Nginx del servidor apuntando a `cms-web:8080`, un `release.yml` por tag y un caso nuevo en `deploy.sh` que despliegue ambas imágenes con el mismo tag. Cambia `app_repositories` en Terraform.
- **Falta ver:** `compose.prod.yaml`, `docker/nginx/nginx.conf`, `docker/entrypoint.sh`, `scripts/deploy.sh` y `.env.example` del repo.
- **Estado:** pendiente de diseño. El workflow `deploy` actual no se toca hasta saber si ese despliegue por SSH está en uso.
