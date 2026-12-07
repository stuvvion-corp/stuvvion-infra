# infra-terraform · Crea la infraestructura AWS

Terraform ≥ 1.7, proveedor AWS ~> 5.60. Un solo `apply` crea:

| Recurso | Detalle |
|---|---|
| 3 VPC (us-east-1, us-east-2, us-west-2) | Subred pública + Internet Gateway, **sin NAT Gateway** (ahorro ≈ $98/mes). |
| 3 EC2 Ubuntu 24.04 ARM64 | t4g.small (nodo 1), t4g.small (nodo 2), t4g.micro (nodo 3); gp3 cifrado; IMDSv2 obligatorio; Elastic IP. |
| Security Groups | Nodos 1 y 2: 80/443 **solo desde la IP del gateway**; nodo 3: 80/443 públicos; **22 nunca**. |
| IAM | Rol de nodo (SSM + ECR lectura + bucket S3) y rol OIDC `stuvvion-github-deploy` para GitHub Actions. |
| S3 | Bucket privado cifrado, versionado, expiración 30 d (`db/`) y 14 d (`artifacts/`). |
| ECR | `stuvvion/management-api`, `stuvvion/stuvcommerce-api`, `stuvvion/stuvgraph-cms` (tags inmutables, escaneo al subir). |
| Budgets | Alertas a $40 / $80 / $150 / $185 por correo. |

## Pasos

1. Credenciales: `aws configure sso` (usuario con permisos de administrador solo para el primer apply) y `aws sts get-caller-identity`.
2. **Estado remoto (una sola vez, a mano):**
   ```bash
   aws s3api create-bucket --bucket stuvvion-tfstate --region us-east-1
   aws s3api put-bucket-versioning --bucket stuvvion-tfstate --versioning-configuration Status=Enabled
   aws s3api put-public-access-block --bucket stuvvion-tfstate --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
   aws dynamodb create-table --table-name stuvvion-tfstate-lock --attribute-definitions AttributeName=LockID,AttributeType=S --key-schema AttributeName=LockID,KeyType=HASH --billing-mode PAY_PER_REQUEST --region us-east-1
   ```
   Descomenta el bloque `backend "s3"` de `versions.tf`.
3. `cp terraform.tfvars.example terraform.tfvars` y edita `budget_alert_email`, `github_repositories` (lista de repos), `backup_bucket_name` (único global).
4. `terraform init && terraform fmt -check && terraform validate && terraform plan -out tf.plan` — revisa el plan.
5. `terraform apply tf.plan`. Anota `terraform output` (IPs, IDs de instancia, ARN del rol, registro ECR).
6. Crea los registros DNS que lista `dns_records_to_create` (todos apuntan a la IP del **nodo 3**).
7. Espera ~5 min al bootstrap y verifica por SSM (ver `comun/README-comun.md`).

## Operación

- Cambiar tamaño de nodo (auditoría Mes 4): edita `node1_instance_type` y `terraform apply` (reinicia la instancia, ~2 min de corte).
- Réplica de PostgreSQL del nodo 1: `enable_pg_replica_access=true` abre 5432 solo a la IP del nodo 2 (requiere además TLS en Postgres; ver `README-servidor2-apps.md`).
- Destruir: `terraform destroy` falla a propósito si el bucket tiene objetos; vacíalo antes.

## Estado

Escrito y revisado; **no ejecutado** (sin cuenta AWS ni binario Terraform en el entorno de redacción). Corre `validate` y `plan` antes del primer `apply`. El `thumbprint_list` del OIDC de GitHub es el publicado actualmente; AWS ya valida el proveedor sin depender de él.
