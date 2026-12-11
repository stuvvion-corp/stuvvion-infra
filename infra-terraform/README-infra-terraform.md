# infra-terraform · Infraestructura AWS en dos fases

Terraform ≥ 1.7, proveedor AWS ~> 5.60, una sola región (`us-east-1`). La variable `enable_db_node` decide la topología:

| | Fase 1 · `enable_db_node = false` (actual) | Fase 2 · `enable_db_node = true` |
|---|---|---|
| Instancias | 1 × t4g.large (8 GB): todo | APP t4g.medium + DB t4g.medium |
| Disco | APP 80 GB gp3 | APP 80 GB gp3 · DB 80 GB gp3 |
| Costo estimado | **$32.72/mes** | $42.78/mes |
| PostgreSQL | En el nodo APP (perfil `single-node`) | En el nodo DB, IP privada `10.10.2.10` |

Qué crea siempre: VPC, 2 subredes públicas, Internet Gateway, Security Groups (`app`: 80/443; `db`: 5432 solo desde `app`), EIP del APP, IAM/SSM, S3, ECR, Budgets y rol OIDC para GitHub. El nodo DB, su EIP y su asociación existen solo con `enable_db_node = true`. El nodo DB tiene `prevent_destroy`.

## Precio

Las instancias se pagan con un **EC2 Instance Savings Plan de 3 años, sin pago inicial** (familia t4g, us-east-1; 21.17 USD/mes para t4g.large). Terraform no compra planes: se compran en la consola. La etiqueta `PricingModel` de los recursos documenta el modelo.

## Pasos (primer apply, fase 1)

1. Credenciales: `aws configure sso` y `aws sts get-caller-identity`.
2. Estado remoto (una sola vez): crea el bucket `stuvvion-tfstate` (versionado, cifrado y sin acceso público) y ejecuta `terraform init -migrate-state`. El bloqueo usa el propio S3 (`use_lockfile`), sin tabla DynamoDB.
3. `cp terraform.tfvars.example terraform.tfvars` y completa `budget_alert_email`, `github_repositories`, `backup_bucket_name`. Deja `enable_db_node = false`.
4. `terraform init && terraform fmt -check && terraform validate && terraform plan -out tf.plan`.
5. `terraform apply tf.plan`. Anota `terraform output app_public_ip`.
6. Crea los registros DNS de `dns_records_to_create` (todos apuntan a la IP del APP).
7. Espera ~5 min al bootstrap y verifica por SSM (`comun/README-comun.md`).

## Pasar a fase 2

Sigue `MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md`. En resumen: respaldo, detener escrituras, `enable_db_node = true` y `app_instance_type = "t4g.medium"`, `terraform apply`, restaurar en el nodo DB, cambiar `COMPOSE_PROFILES` y `DB_HOST` en el APP.

## Operación

- Cambiar tamaño: `app_instance_type` o `db_instance_type` y `terraform apply`. Un cambio de tipo reinicia la instancia (~2 min).
- `app_volume_gb` se mantiene en 80 GB: reducirlo reemplaza la instancia.
- Destruir: `terraform destroy` falla si el bucket tiene objetos; vacíalo antes. Con el nodo DB creado, `prevent_destroy` también lo impide.

## Estado

Escrito y revisado; **no ejecutado** (sin cuenta AWS ni Terraform en el entorno de redacción). Corre `validate` y `plan` antes del primer `apply`.
