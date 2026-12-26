# Despliegue de STUV Enterprise CX (API y web)

Un dominio, `cx.stuvvion.com`, para todo:

| Dirección | Qué es |
|---|---|
| `/` | La web (`cx-web`) |
| `/api/` | La API (`cx-api`), con la conexión en vivo. La persona inicia sesión contra Management (`api.stuvvion.com`) |
| `/public/sso/…` | Entrada con la cuenta de cada empresa |
| `/public/mail/…` | Vuelta de Microsoft cuando una empresa conecta su correo |
| `/m/…` | Enlaces y bajas de los envíos a clientes |
| `/p/…` | Páginas públicas de captación |
| `/public/webchat/…` | El chat que se incrusta en la web de cada cliente |
| `/webhooks/channels/…` | Avisos de los proveedores de mensajería |
| `/intake/v1/…` | Entrega de archivos desde sistemas de bancos |

`/internal` y `/actuator` no se publican, salvo `/actuator/health` para el monitor.

Se hace una vez, en este orden. Las versiones siguientes solo necesitan el paso 6. Todo lo de esta guía, menos lo que toca AWS, Management, DNS y el certificado real, se ensaya antes con `ensayo/cx/ensayar.sh`.

## Antes de empezar: ¿cabe?
CX suma 832 MB de límites. Con **todos** los servicios del servidor encendidos, los límites llegan a 6,6 GB de los 8 GB. Cabe, con poco margen: en el ensayo, la API usó 500 MB con una sola persona. Mide antes y después:
```bash
free -h; docker stats --no-stream
```
Si la memoria disponible baja de 1 GB, amplía la instancia o pasa al segundo nodo (`docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`) antes de dar acceso a clientes.
En este servidor **no caben** el nodo de voz ni ClamAV: necesitan otro. Sin ellos, las llamadas se hacen con teléfonos externos y los archivos quedan marcados «sin analizar».

## 1. DNS
En IONOS, registro A `cx` → IP del servidor. El certificado es uno para todos los dominios: **si uno solo no apunta al servidor, no se emite**. En el Mac, todos deben mostrar la misma IP:
```bash
for d in api shop cms manager studio invoice e-invoice pay payments cobros erp cx; do echo "$d $(dig +short $d.stuvvion.com A | tail -1)"; done
```

## 2. Mac: repositorios de imágenes
```bash
cd stuvvion-infra && git checkout main && git pull
cd infra-terraform
for r in stuv-enterprise-cx stuv-enterprise-cx-app; do
  grep -q "\"stuvvion-corp/$r\"" terraform.tfvars || R=$r ID=$(gh api repos/stuvvion-corp/$r --jq .id) \
    perl -i -pe 's/^(\s*github_repositories\s*=\s*\{.*)$/$1\n  "stuvvion-corp\/$ENV{R}" = "$ENV{ID}"/' terraform.tfvars
done
terraform plan
```
Debe **crear** los repositorios `stuv-enterprise-cx` y `stuv-enterprise-cx-web` con su política de limpieza, y **cambiar** el rol de despliegue y su permiso. Nada más, y nada destruido: si aparece `destroy` o `must be replaced`, no apliques. Si cuadra:
```bash
terraform apply
ROLE=$(terraform output -raw github_deploy_role_arn); NODE=$(terraform output -raw app_instance_id)
for r in stuv-enterprise-cx stuv-enterprise-cx-app; do
  gh variable set AWS_DEPLOY_ROLE_ARN -R stuvvion-corp/$r -b "$ROLE"
  gh variable set APP_INSTANCE_ID    -R stuvvion-corp/$r -b "$NODE"
done
cd ..
```

## 3. Secretos
**Antes de copiar los archivos nuevos**: con `config.env`, `render-env.sh` falla para todos los servicios si falta un secreto de `secrets.list`.

| Nombre | Cómo |
|---|---|
| `CX_DB_APP_PASSWORD` | `openssl rand -hex 32` |
| `CX_DB_MIGRATOR_PASSWORD` | `openssl rand -hex 32` |
| `CX_ENCRYPTION_KEY` | `openssl rand -base64 32` |

Si el servidor usa `config.env`, desde el Mac (van a SSM y no reemplazan uno que ya exista):
```bash
put() { aws ssm put-parameter --region us-east-1 --type SecureString --name /stuvvion/prod/$1 --value "$2" >/dev/null && echo "ok $1"; }
put CX_DB_APP_PASSWORD "$(openssl rand -hex 32)"; put CX_DB_MIGRATOR_PASSWORD "$(openssl rand -hex 32)"; put CX_ENCRYPTION_KEY "$(openssl rand -base64 32)"
```
Si no, añádelos a `/opt/stuvvion/.env`.

**Guarda una copia de `CX_ENCRYPTION_KEY` fuera del servidor.** No va en los respaldos. Cifra los adjuntos, documentos y archivos importados, el segundo paso y las claves de canales y correos: **si se pierde, los archivos no se recuperan**, ni con el respaldo.

Opcionales, con `put` o en `.env` cuando los tengas: `CX_AI_KEY` (IA de Claude, de pago) y `CX_MICROSOFT_CLIENT_SECRET` ([correo de cada empresa](#correo)). En el paso 4 quedan declarados vacíos.

## 4. Servidor: archivos, configuración y base
En el Mac: `aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1` y `aws s3 cp comun/backup-db.sh s3://stuvvion-db-backups-prod/bootstrap/backup-db.sh --region us-east-1`.

En el servidor, como `ubuntu`:
```bash
cd /opt/stuvvion
cp docker-compose.yml docker-compose.yml.antes; cp config/nginx.conf config/nginx.conf.antes; cp scripts/backup-db.sh backup-db.sh.antes
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env' --region us-east-1
aws s3 cp s3://stuvvion-db-backups-prod/bootstrap/backup-db.sh scripts/backup-db.sh --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf && chmod 750 scripts/*.sh
diff docker-compose.yml.antes docker-compose.yml; diff config/nginx.conf.antes config/nginx.conf   # que no se pierda un cambio tuyo

F=.env; [ -f config.env ] && F=config.env; cp $F $F.antes; [ -n "$(tail -c1 $F)" ] && echo >> $F
add() { grep -q "^$1=" $F || echo "$1=$2" >> $F; }
add CX_TAG 0.0.0
add CX_WEB_TAG 0.0.0
add CX_PUBLIC_URL https://cx.stuvvion.com
add CX_AUTH_BASE_URL https://api.stuvvion.com
add CX_OPERATOR_ORGANIZATION ""
add CX_ALLOWED_ORGANIZATIONS ""
add CX_MICROSOFT_CLIENT_ID ""
for v in CX_PREVIOUS_KEYS CX_AI_KEY CX_MICROSOFT_CLIENT_SECRET; do add $v ""; done   # secretos opcionales: el valor, si lo hay, va en SSM
grep -q '^CORS_ALLOWED_ORIGINS=.*cx\.stuvvion' $F || sed -i '/^CORS_ALLOWED_ORIGINS=/s#\(["'"'"']\?\)$#,https://cx.stuvvion.com\1#' $F
grep -q '^BACKUP_DATABASES=.*stuvcx' $F || sed -i 's/^\(BACKUP_DATABASES="[^"]*\)"/\1 stuvcx"/' $F
grep -E '^(CORS_ALLOWED_ORIGINS|BACKUP_DATABASES|CX_)' $F | grep -vE 'PASSWORD|KEY'   # revisa las líneas

[ -f config.env ] && ./scripts/render-env.sh
docker compose config -q && echo CONFIG-OK
./scripts/cx-db.sh
```
**Quién puede entrar.** Busca los identificadores de las organizaciones en Management:
```bash
docker compose exec -T postgres psql -U postgres -d management -c "SELECT id, slug, name FROM organizations.organization ORDER BY created_at;"
```
En el mismo archivo, escribe el de STUVVION en `CX_OPERATOR_ORGANIZATION` y los de tus clientes, separados por comas, en `CX_ALLOWED_ORGANIZATIONS`. Con las dos vacías no entra nadie. La API ya permite que STUVVION autorice clientes sin tocar el servidor, pero la aplicación todavía no tiene esa pantalla: por ahora, cada cliente nuevo se añade aquí. Tras cambiar cualquiera: `[ -f config.env ] && ./scripts/render-env.sh; docker compose up -d cx-api`.

## 5. Servidor: certificado, proxy y Management
```bash
sudo bash scripts/issue-cert.sh stuvvion.com TU_CORREO
docker compose up -d --no-deps --force-recreate nginx management-api
docker compose exec nginx nginx -t
```
Corte de uno o dos minutos en todos los dominios. Hasta el paso 6, `cx.stuvvion.com` responde 502.

## 6. Mac: publicar
Primero la API y después la web. Con Docker en marcha, sesión de AWS, JDK 25 (API), JDK 21 y Node 24 (web), y los dos repositorios junto a `stuvvion-infra`:
```bash
ops/release.sh cx-api 1.0.0
ops/release.sh cx-web 1.0.0
```
También con etiquetas (`release` de `LEVANTAR-TODO.md`, paso 8), si las Actions del repositorio funcionan. El de la web es privado y no corren hasta arreglar la facturación de GitHub.
Tras el primer arranque sano, `deploy.sh` añade el perfil `stuvcx` a `COMPOSE_PROFILES`.

## 7. Comprobar
```bash
for u in / /actuator/health /api/v1/customers /p/no-existe /actuator/prometheus /internal/telephony/directory; do curl -s -o /dev/null -w "%{http_code} $u\n" https://cx.stuvvion.com$u; done
```
Esperado: `200`, `200`, `401`, `404`, `404`, `404`. Después:
1. Entra en `https://cx.stuvvion.com` con la cuenta propietaria de la organización de STUVVION y crea su espacio. Es la primera prueba con el Management real.
2. Activa tu verificación en dos pasos y, en la configuración del espacio, exígela al menos a quien administra (`security.secondStep`: `privileged`). Viene opcional.
3. Añade un cliente a `CX_ALLOWED_ORGANIZATIONS` (paso 4) y pide a su persona propietaria que entre y cree su espacio.
4. Invita a una persona y comprueba que le llega el correo.
5. Publica una página de captación y ábrela desde un teléfono.
6. Corre un respaldo y ensáyalo: `./scripts/backup-db.sh && ./scripts/cx-restore.sh db/db/stuvcx-FECHA.sql.gz`.

Monitor externo: `monitored_hosts = { cx = "cx.stuvvion.com" }` en `terraform.tfvars` (detalles en `STUVPAYMENTS-DESPLIEGUE.md`).

## Correo
CX envía por el mismo Resend y remitente que Management (`SMTP_*` y `ADMIN_MAIL_FROM`): no hay nada nuevo que configurar. Por ahí salen las invitaciones y los avisos de quien no conecte su propio correo, y cuentan en la cuota de STUVVION.

**Correo de cada empresa.** Cada cliente conecta el suyo desde la aplicación, y lo suyo deja de gastar esa cuota. Llega con una versión de CX posterior a la que se ensayó aquí. Con usuario y clave (SMTP) no hay nada que preparar en el servidor. Para el botón de Microsoft (Outlook y Microsoft 365), una sola vez:
1. En `entra.microsoft.com` → Registros de aplicaciones → Nuevo registro. Cuentas: de cualquier organización **y** personales. Plataforma **Web**, con esta URI de redirección: `https://cx.stuvvion.com/public/mail/callback`.
2. Permisos de API, delegados, de Microsoft Graph: `Mail.Send`, `Mail.Read`, `User.Read`, `openid`, `email`, `profile` y `offline_access`. Los de Outlook para cuentas personales los pide CX al entrar. Más detalle en `docs/correo.md` de `stuv-enterprise-cx`.
3. Certificados y secretos → Nuevo secreto. **Apunta cuándo caduca** (24 meses como máximo): ese día dejan de enviar los correos conectados con Microsoft.
4. Escribe el identificador de la aplicación en `CX_MICROSOFT_CLIENT_ID` y el secreto en `CX_MICROSOFT_CLIENT_SECRET` (paso 3), y aplica: `[ -f config.env ] && ./scripts/render-env.sh; docker compose up -d cx-api`.
5. Verifica el editor de la aplicación (Personalización de marca). Sin eso, muchas empresas necesitarán que su administrador la apruebe.

## Volver atrás
`ops/release.sh cx-api <version-anterior> --solo-desplegar`. Las migraciones de la base no se deshacen: si una versión cambió la base y hay que volver a la de antes, restaura el respaldo previo. Por eso conviene un `./scripts/backup-db.sh` justo antes de publicar.

## Respaldo y recuperación
Cada noche, a las 02:00 UTC, `backup-db.sh` guarda en S3 la base (`db/db/stuvcx-…sql.gz`) y los adjuntos con la clave del servidor SFTP (`db/db/cx-files-…tar.gz`), 30 días.

**Lo que se puede perder:** hasta 24 horas de trabajo, lo hecho desde el último respaldo. Para un banco puede ser demasiado; bajar a minutos exige archivado continuo de PostgreSQL (WAL), que no está montado.

| Caso | Qué hacer |
|---|---|
| Comprobar que el respaldo sirve (cada mes) | `./scripts/cx-restore.sh db/db/stuvcx-FECHA.sql.gz`. No toca el servicio |
| Volver a un respaldo | El mismo con `--activar`. La base actual se conserva con otro nombre |
| Reponer adjuntos | `./scripts/cx-restore.sh --archivos db/db/cx-files-FECHA.tar.gz` |
| Servidor nuevo | Con la **misma** `CX_ENCRYPTION_KEY`: pasos 4 y 5, `docker compose up -d --wait postgres`, `cx-db.sh`, los dos `cx-restore.sh` y el paso 6 con `--solo-desplegar` |

`restore-db.sh` no sirve para poner CX en marcha: deja las tablas a nombre de `postgres`, y de quién son depende el aislamiento entre clientes. Usa `cx-restore.sh`.

## SFTP para bancos (opcional)
1. En `terraform.tfvars`: `cx_sftp_cidrs = { banco = "IP-FIJA-DEL-BANCO/32" }`. `terraform plan` debe crear solo una regla por banco.
2. En la configuración: `CX_SFTP_PORT=2222`, `CX_SFTP_BIND=0.0.0.0`, `CX_SFTP_ADDRESS=cx.stuvvion.com:2222`, y `docker compose up -d cx-api`.

## Lo que este despliegue no incluye
- **Telefonía propia:** otro servidor con IP fija, sus puertos y un carrier (`telephony/README.md` de `stuv-enterprise-cx`). Sin ella tampoco hay grabaciones ni transcripción.
- **Antivirus:** ClamAV en otro servidor o ampliando este, y su dirección en `CX_INGESTION_CLAMAV`.
- **WhatsApp, Messenger, Instagram, SMS y correo de atención:** están programados y probados contra simuladores, no con cuentas reales. Prueba cada uno con la primera cuenta antes de ofrecerlo.
- **Dominio propio en las páginas de captación:** cada dominio necesita su bloque de Nginx y su certificado. Mientras tanto salen en `cx.stuvvion.com/p/…`.

Antes de cargar datos de clientes: `docs/seguridad.md` de `stuv-enterprise-cx` (plazos de conservación con asesoría legal y prueba de intrusión).
