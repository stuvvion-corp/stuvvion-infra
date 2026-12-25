# aws_cloud · STUVVION · Infraestructura AWS (v3.1, dos nodos)

Paquete para crear la infraestructura en AWS y desplegar STUVVION: Management, StuvCommerce, StuvGraph CMS, Manager web y sitio público.

## Fase actual: un servidor

Por ahora se despliega **un solo servidor** (`t4g.large`, 8 GB), que corre todo: Nginx, apps, Redis, PostgreSQL y Uptime Kuma. Costo estimado: **$32.72/mes** con Savings Plan EC2 de 3 años, sin pago inicial.

La arquitectura de **dos nodos** (APP + DB) ya está definida en Terraform. Se activa cuando decidas, con `enable_db_node = true` y `app_instance_type = "t4g.medium"`. El paso a paso, con respaldo, restauración y reversión, está en `docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`. Costo con dos nodos: **$42.78/mes** con Savings Plan.

## Topología objetivo (dos nodos)

```
Internet ──► APP (t4g.medium, 80/443 públicos)
              ├─ Nginx: TLS Let's Encrypt, routing por host, estáticos
              ├─ api.<dominio>     → Management API
              ├─ shop.<dominio>    → StuvCommerce API
              ├─ cms.<dominio>     → StuvGraph CMS (+ cola)
              ├─ manager / www     → estáticos en disco
              └─ Redis (2 instancias: management y apps)
                    │ PostgreSQL 5432 (red privada, SG de APP → SG de DB)
                    ▼
            DB (t4g.medium, sin puertos públicos)
              ├─ PostgreSQL 17: management, stuvcommerce, stuvgraph
              └─ Uptime Kuma (acceso por SSM)
```

## Mapa del paquete

| Carpeta / archivo | Qué hace | README |
|---|---|---|
| `docs/GUIA_Creacion_Repositorio_y_Despliegue_v3.1.docx` | **Paso a paso** para crear el repositorio, desplegar y verificar. Empieza aquí. | — |
| `docs/Documentacion_Tecnica_Despliegue_AWS_STUVVION_v3.1.docx` | Arquitectura, dimensionamiento, costos, seguridad y auditoría. | — |
| `docs/Arquitectura_Despliegue_AWS_STUVVION_CONSOLIDADO_v3.1.xlsx` | Libro Excel: topología, presupuesto, memoria, matriz de escalado, checklist y comandos. | — |
| `infra-terraform/` | VPC, EC2 (una en fase 1; dos con `enable_db_node = true`), EIP, Security Groups, IAM/SSM, S3, ECR, Budgets y rol OIDC de GitHub. | `README-infra-terraform.md` |
| `comun/` | Script de SO (swap, Docker, logs) y respaldo de PostgreSQL a S3. | `README-comun.md` |
| `servidor-app/` | Nodo APP: Nginx, Management, StuvCommerce, StuvGraph CMS, Redis. En modo un servidor también PostgreSQL y Uptime Kuma (perfil `single-node`). | `README-servidor-app.md` |
| `docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md` | Runbook para pasar de un servidor a dos nodos. | — |
| `docs/documentation-deploy.md` · `docs/errors-implementation.md` | Estado del despliegue y registro de errores históricos (causa, solución, prevención). | — |
| `ops/estado.sh` | Estado real desde el Mac, solo lectura: instancia, DNS, OIDC, ECR y GitHub. | — |
| `ensayo/cx/` | Ensayo local del despliegue de STUV Enterprise CX, con respaldo y restauración. | `README.md` |
| `servidor-db/` | Nodo DB: PostgreSQL 17 (3 bases) y Uptime Kuma. | `README-servidor-db.md` |
| `ci-cd/` | Workflows de GitHub Actions (imagen → ECR → SSM; front → S3 → SSM). | `README-ci-cd.md` |

## Orden de ejecución

1. `docs/GUIA_Creacion_Repositorio_y_Despliegue_v3.1.docx`, secciones 1 y 2 (cuenta, repo, Terraform).
2. `infra-terraform/` → `terraform apply`.
3. En cada nodo, por SSM: verificar el bootstrap (`comun/README-comun.md`).
4. Nodo APP en modo un servidor (`servidor-app/README-servidor-app.md`). Nginx arranca después del certificado.
5. Más adelante, si activas el nodo DB: `servidor-db/README-servidor-db.md` y `docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`.
6. Workflows de `ci-cd/` en cada repo de aplicación.

## Estado de validación (honesto)

- Terraform, Compose y scripts están listos para ambas fases, pero **no se ejecutaron** (no hay cuenta AWS ni Terraform en el entorno de redacción). Ejecuta `terraform fmt -check && terraform validate && terraform plan` antes de aplicar, y `docker compose config -q` en cada nodo.
- Las variables de entorno de las apps salen de sus `application.properties` / `docker-compose.prod.yml`; si una app añade variables nuevas, súmalas al `.env.example` del nodo correspondiente.

## Reglas de seguridad que no se rompen

- Nunca subir `.env`, claves ni `terraform.tfvars` a Git (los `.gitignore` lo evitan).
- Puerto 22 cerrado siempre. PostgreSQL y Redis nunca se publican a Internet.
- Respaldos cifrados (SSE-S3) con acceso público bloqueado y restauración probada con `restore-db.sh`.
