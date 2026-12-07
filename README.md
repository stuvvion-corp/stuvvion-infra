# aws_cloud · STUVVION · Infraestructura AWS lista para producción

Paquete único para **crear la infraestructura en AWS y desplegar las apps de STUVVION** (Management, StuvCommerce, StuvGraph CMS, Manager web y sitio público). Reemplaza al paquete anterior (que asumía una API Node/Celery genérica).

## Mapa del paquete

| Carpeta / archivo | Qué hace | README |
|---|---|---|
| `docs/GUIA_Creacion_Repositorio_y_Despliegue.docx` | **Paso a paso** para crear el repositorio de infraestructura, subir este paquete, conectar GitHub↔AWS y desplegar. Empieza aquí. | (es el documento) |
| `docs/Documentacion_Tecnica_Despliegue_AWS_STUVVION_v3.docx` | Arquitectura, costos, SO/swap/logs, despliegue por servidor, auditoría de Mes 4. | — |
| `docs/Arquitectura_Despliegue_AWS_STUVVION_CONSOLIDADO_v3.xlsx` | **Único** libro Excel (reemplaza a los 4 anteriores): topología, presupuesto, matriz Mes 4, checklist, comandos, apps y recursos Terraform. | — |
| `infra-terraform/` | Crea VPC×3 regiones, 3 EC2, EIP, IAM/SSM, S3, ECR, Budgets y el rol OIDC de GitHub. | `README-infra-terraform.md` |
| `comun/` | Script de SO (swap, Docker, logs) y respaldo a S3. Se ejecuta en los 3 nodos. | `README-comun.md` |
| `servidor1-core/` | Nodo 1 (us-east-1): API de Management + PostgreSQL + Redis + Nginx origen. | `README-servidor1-core.md` |
| `servidor2-apps/` | Nodo 2 (us-east-2): StuvCommerce + StuvGraph CMS + PostgreSQL + Redis. | `README-servidor2-apps.md` |
| `servidor3-gateway/` | Nodo 3 (us-west-2): gateway público TLS, front-ends estáticos, Uptime Kuma. | `README-servidor3-gateway.md` |
| `ci-cd/` | Workflows de GitHub Actions (imagen → ECR → SSM; front → S3 → SSM). | `README-ci-cd.md` |

## Arquitectura en una imagen mental

```
Internet ──► Nodo 3 Gateway (us-west-2, único con 80/443 públicos)
              ├─ api.<dominio>     ──► Nodo 1 (Management API)   [respaldo: Nodo 2 profile failover]
              ├─ shop.<dominio>    ──► Nodo 2 (StuvCommerce API)
              ├─ cms.<dominio>     ──► Nodo 2 (StuvGraph CMS)
              ├─ manager.<dominio> ──► estáticos en el propio gateway
              └─ www.<dominio>     ──► estáticos en el propio gateway
Nodos 1 y 2 aceptan 443 SOLO desde la IP del gateway. Puerto 22 cerrado: acceso por SSM.
Autenticación, planes y pagos viven únicamente en Management (sin Keycloak).
```

## Orden de ejecución

1. `docs/GUIA_Creacion_Repositorio_y_Despliegue.docx` secciones 1–3 (cuenta AWS, repo, estado de Terraform).
2. `infra-terraform/` → `terraform apply` (README-infra-terraform.md).
3. En cada nodo (por SSM): verificar el bootstrap (`README-comun.md`).
4. Nodo 1 → Nodo 2 → Nodo 3 (cada README).
5. Subir los workflows de `ci-cd/` a cada repo de aplicación y desplegar con una etiqueta `vX.Y.Z`.
6. Verificación final: hoja `Comandos_Verificacion` del Excel.

## Estado de validación (honesto)

- Terraform, Compose y scripts **se escribieron y revisaron, pero no se ejecutaron** (no hay cuenta AWS ni Terraform en el entorno de redacción). Ejecuta `terraform fmt -check && terraform validate && terraform plan` antes de aplicar y `docker compose config -q` en cada nodo.
- Las variables de entorno de las apps salen de sus `application.properties` / `docker-compose.prod.yml`; si una app añade variables nuevas, súmalas al `.env.example` de su servidor.

## Reglas de seguridad que no se rompen

- Nunca subir `.env`, claves ni `terraform.tfvars` a Git (los `.gitignore` incluidos lo evitan).
- Puerto 22 cerrado siempre. PostgreSQL y Redis nunca se publican.
- Respaldos cifrados (SSE-S3) con acceso público bloqueado y restauración probada con `restore-db.sh`.
