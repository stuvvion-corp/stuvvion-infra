# ci-cd · Pipelines de despliegue (GitHub Actions)

Autenticación sin claves: GitHub asume el rol `stuvvion-github-deploy` por OIDC (creado por Terraform). Despliegue sin SSH: AWS Systems Manager ejecuta `deploy.sh` (APP) o `deploy-static.sh` (APP).

| Workflow | Repos donde se copia | Qué hace |
|---|---|---|
| `.github/workflows/deploy-api.yml` | management, stuvcommerce, stuvgraph-cms | `v*` → build ARM64 nativo → ECR (tag inmutable) → SSM `deploy.sh <servicio> <tag>` |
| `.github/workflows/deploy-frontend.yml` | Manager web, sitio público | `v*` → build → S3 `artifacts/` → SSM `deploy-static.sh` |

## Valores por repositorio backend

| Repo | `IMAGE` (ECR) | `SERVICE` (compose en APP) |
|---|---|---|
| management | `management-api` | `management-api` |
| stuvcommerce | `stuvcommerce-api` | `commerce-api` |
| stuvgraph-cms | `stuvgraph-cms` | `cms` |

## Variables de repositorio (Settings → Secrets and variables → Variables)

| Variable | Valor |
|---|---|
| `AWS_DEPLOY_ROLE_ARN` | `terraform output github_deploy_role_arn` |
| `APP_INSTANCE_ID` | `terraform output app_instance_id` (único nodo con despliegues) |
| `BACKUP_BUCKET`, `PUBLIC_API_URL` | solo para front-ends |

Ninguna es secreta; no hay claves de AWS en GitHub. Los despliegues del backend nunca tocan el nodo DB.

## Revertir

Vuelve a ejecutar el workflow con la etiqueta anterior, o `/opt/stuvvion/scripts/deploy.sh <servicio> <tag-anterior>` en el nodo APP. Los tags de ECR son inmutables: nunca reutilices uno.
