# Despliegue manual, sin GitHub Actions

Se publica desde tu Mac con un comando. No consume minutos de Actions y no compila en el servidor.

```bash
cd ~/ruta/a/stuvvion-infra && git pull
ops/release.sh management-api 1.0.21
```

`ops/release.sh` hace lo mismo que hacía el workflow: baja `main`, ejecuta las pruebas, construye la imagen `linux/arm64`, la sube a ECR y ejecuta `deploy.sh` en el servidor por SSM. Si algo falla, se detiene antes de tocar producción.

> **Estado:** el flujo se probó con AWS y Docker simulados. Falta el primer despliegue real.

## 1. Preparar la Mac (una sola vez)

1. Docker Desktop en marcha (`docker info`).
2. AWS CLI con sesión en la cuenta de STUVVION: `aws sts get-caller-identity`. Hace falta permiso para subir a ECR y para `ssm:SendCommand`.
3. JDK 25 para los backends, JDK 17 para `manager`, JDK 21 y Node 22 para `einvoicing-app`.
4. Los repos en la misma carpeta que `stuvvion-infra`. Si están en otra: `export REPOS_DIR=/ruta/a/los/repos`.

```bash
for r in management stuvcommerce einvoicing manager einvoicing-app stuvpayments-api; do git clone https://github.com/stuvvion-corp/$r; done
```

## 2. Apagar Actions (una sola vez)

En cada repo: Settings → Actions → General → **Disable actions**. Es reversible y no borra los workflows.

Hazlo aunque hoy no corran: el uso incluido se renueva cada ciclo de facturación. Si los workflows siguen activos, cada push volverá a gastarlo y un tag `v*` publicará por su cuenta la misma versión que ya subiste a mano.

## 3. Publicar una versión

| Servicio | Repo | Último tag (23-dic-2026) | Siguiente |
|---|---|---|---|
| `management-api` | `management` | 1.0.20 | 1.0.21 |
| `commerce-api` | `stuvcommerce` | 1.1.1 | 1.1.2 |
| `einvoicing-api` | `einvoicing` | 1.0.4 | 1.0.5 |
| `stuvpayments-api` | `stuvpayments-api` | sin publicar | 1.0.0 (antes: `servidor-app/STUVPAYMENTS-DESPLIEGUE.md`) |
| `manager-web` | `manager` | 1.0.30 | 1.0.31 |
| `einvoicing-web` | `einvoicing-app` | 1.0.1 | 1.0.2 |

1. El cambio está en `main` en GitHub.
2. Haz un respaldo de la base si la versión trae migraciones. En el servidor: `/opt/stuvvion/scripts/backup-db.sh`.
3. `ops/release.sh <servicio> <version>`. Las versiones no se reutilizan.
4. Comprueba el servicio (sección 5).
5. Con Actions apagado, guarda el tag: `git tag v1.0.21 && git push origin v1.0.21`.

`--sin-pruebas` omite las pruebas. Úsalo solo si ya las ejecutaste sobre ese mismo commit.

Los servicios `cms`, `graph-api` y `stuvgraph-app` no están en el script.

## 4. Volver a la versión anterior

```bash
ops/release.sh management-api 1.0.20 --solo-desplegar
```

ECR guarda las últimas 15 imágenes de cada servicio. Las migraciones de base de datos no se revierten: deben ser compatibles con la versión anterior.

## 5. Comprobar

```bash
aws ssm start-session --target i-0d351ee8cdc505bdc --region us-east-1
sudo -iu ubuntu; cd /opt/stuvvion
docker compose ps
docker compose logs --tail=100 management-api
```

## 6. Cambiar solo configuración

Edita `/opt/stuvvion/config.env`, o `.env` si `config.env` no existe. Después, en el servidor:

```bash
./scripts/render-env.sh && docker compose up -d management-api
```

Las claves de `secrets.list` (por ejemplo `NUVEI_APP_KEY`) van en SSM si usas `config.env`: ver `servidor-app/docs/SECRETS_SSM.md`.

Si cambian archivos de `servidor-app/` (compose, nginx, scripts), hay que copiarlos a `/opt/stuvvion/`: el script no los actualiza.

Para `nginx.conf`, cambia `your-domain.com` por `stuvvion.com`, compáralo con el que está en uso y aplica: `docker compose exec nginx nginx -t && docker compose restart nginx`.

## 7. Alternativas y costo

| Opción | Costo | Cuándo conviene |
|---|---|---|
| **Mac + `ops/release.sh`** (recomendada) | Sin costo de compilación | Ahora: una o dos personas publican |
| Runner propio de GitHub en la Mac | GitHub no lo cobra hoy | Si quieres que un tag vuelva a publicar solo. La Mac debe estar encendida, y GitHub aplazó un cobro por este uso, sin fecha |
| AWS CodeBuild | 100 minutos gratis al mes en `arm1.small` | Si la Mac no está disponible. Hay que configurarlo |
| `git pull` y compilar en el servidor | Sin costo adicional | No recomendado |

Compilar en el servidor es lo más arriesgado. Tiene 8 GB y los contenedores ya tienen asignados unos 4,5 GB, así que un build de Gradle compite con la base de datos y las APIs en producción. Además, el servidor solo puede leer de ECR, y `deploy.sh` descarga la imagen de ahí.

Fuentes: [uso incluido y runners propios en GitHub](https://docs.github.com/en/billing/concepts/product-billing/github-actions), [cobro aplazado de runners propios](https://github.com/resources/insights/2026-pricing-changes-for-github-actions), [precios de CodeBuild](https://aws.amazon.com/codebuild/pricing).
