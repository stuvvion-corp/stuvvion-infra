# ci-cd · Pipelines de despliegue (GitHub Actions)

Autenticación sin claves: GitHub asume el rol `stuvvion-github-deploy` por OIDC (creado por Terraform). Despliegue sin SSH: AWS Systems Manager ejecuta `deploy.sh` en el nodo.

| Workflow | Repos donde se copia | Qué hace |
|---|---|---|
| `.github/workflows/deploy-api.yml` | management, stuvcommerce, stuvgraph-cms | `v*` → build ARM64 nativo → ECR (tag inmutable) → SSM `deploy.sh <tag>` |
| `.github/workflows/deploy-frontend.yml` | Manager web, sitio público | `v*` → build → S3 `artifacts/` → SSM `deploy-static.sh` |

## Variables de repositorio (Settings → Secrets and variables → Variables)

| Variable | Valor |
|---|---|
| `AWS_DEPLOY_ROLE_ARN` | `terraform output github_deploy_role_arn` |
| `NODE_INSTANCE_ID` | nodo 1 (`management`) o nodo 2 (`commerce`, `cms`) |
| `GATEWAY_INSTANCE_ID`, `BACKUP_BUCKET`, `PUBLIC_API_URL` | solo para front-ends |

Ninguna es secreta; no hay claves de AWS en GitHub.

## Ajustes por repo

- `APP` (`management-api` | `stuvcommerce-api` | `stuvgraph-cms`), `NODE_REGION` (nodo 1: `us-east-1`; nodo 2: `us-east-2`).
- En el nodo 2 el comando lleva la app: `DEPLOY_CMD: "/opt/stuvvion/scripts/deploy.sh commerce"` (o `cms`).
- Cada repo ya tiene su `Dockerfile` (multi-stage, JRE, usuario no root). El del CMS debe basarse en una imagen PHP-FPM+Nginx que escuche en 8080 y exponga `/up`.
- Añade antes del build los pasos de test/lint propios del repo (los tests los ejecuta el equipo aparte).

## Revertir

Vuelve a ejecutar el workflow con la etiqueta anterior (o `deploy.sh <tag-anterior>` en el nodo). Los tags de ECR son inmutables: nunca reutilices uno.
