variable "project" {
  type    = string
  default = "stuvvion"
}

variable "environment" {
  type    = string
  default = "prod"
}

variable "backup_bucket_name" {
  type        = string
  default     = "stuvvion-db-backups"
  description = "Globally unique S3 bucket for DB backups and bootstrap artifacts."
}

variable "budget_alert_email" {
  type        = string
  description = "E-mail that receives the AWS Budgets alerts."
}

variable "monthly_budget_usd" {
  type    = number
  default = 45
}

variable "budget_thresholds_usd" {
  type        = list(number)
  default     = [35, 40, 45]
  description = "Absolute USD thresholds for ACTUAL spend alerts (no credits are assumed)."
}

variable "github_owner_id" {
  type        = string
  description = "Numeric ID of the GitHub organization (gh api orgs/<org> --jq .id). Needed for immutable OIDC subjects."
}

variable "github_repositories" {
  type        = map(string)
  description = "GitHub repos (owner/name => numeric repository ID, from gh api repos/<owner>/<name> --jq .id) allowed to deploy through OIDC."
}

variable "app_repositories" {
  type = list(string)
  # management-api, stuvcommerce-api, stuvgraph-cms y stuvgraph-api coinciden con servidor-app/docker-compose.yml y los release.yml.
  # stuvgraph-api = StuvGraph 2 (Spring Boot WebFlux, repo stuvvion-corp/stuvgraph-api); convive con stuvgraph-cms hasta el corte.
  # stuvgraph-app = StuvGraph Studio, panel web KMP de StuvGraph 2 (repo stuvvion-corp/stuvgraph-app), en cms.<dominio>/studio/.
  # manager-api aún no tiene servicio en compose: pendiente.
  # stuvvion-infra no genera imagen, por eso no aparece aquí.
  default     = ["management-api", "stuvcommerce-api", "stuvcommerce-web", "stuvgraph-cms", "stuvgraph-api", "einvoicing-api", "einvoicing-web", "stuvpayments-api", "stuvpayments-web", "stuverp-api", "stuverp-web", "stuv-enterprise-cx", "stuv-enterprise-cx-web", "manager-web", "stuvgraph-app"]
  description = "ECR repositories (one per deployable image). Must match compose image names and workflow IMAGE values."
}

# ---- Topology -------------------------------------------------------------
# false = phase 1: one node runs everything (PostgreSQL and Kuma included, COMPOSE_PROFILES=single-node).
# true  = phase 2: the DB node is created; the APP node keeps only the apps. See docs/MIGRACION_UN_SERVIDOR_A_DOS_NODOS.md.
variable "enable_db_node" {
  type        = bool
  default     = false
  description = "Create the separate DB node (phase 2). Do not set false again once the DB node holds data."
}

variable "app_instance_type" {
  type        = string
  default     = "t4g.large"
  description = "APP node type. t4g.large (8 GB) in phase 1 with everything; t4g.medium (4 GB) in phase 2 with apps and Redis only. Pricing: EC2 Instance Savings Plan 3 years, no upfront, bought in the console (not managed by Terraform)."
}

variable "app_volume_gb" {
  type        = number
  default     = 80
  description = "Root volume of the APP node. Kept at 80 GB in both phases: shrinking a root volume forces instance replacement."
}

variable "db_instance_type" {
  type        = string
  default     = "t4g.medium"
  description = "Phase 2, DB node: PostgreSQL 17 (3 databases) and Uptime Kuma. Minimum 4 GB RAM."
}

variable "db_volume_gb" {
  type        = number
  default     = 80
  description = "Phase 2, DB node root volume (OS + PostgreSQL data)."
}

# ---- Network ---------------------------------------------------------------
# Pinned on purpose: both subnets (and the instances in them) live here. Changing it replaces the subnets
# and therefore the instances (phase 1: PostgreSQL data lives on the APP root volume).
variable "availability_zone" {
  type    = string
  default = "us-east-1a"
}

variable "vpc_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

variable "app_subnet_cidr" {
  type    = string
  default = "10.10.1.0/24"
}

variable "db_subnet_cidr" {
  type    = string
  default = "10.10.2.0/24"
}

variable "db_private_ip" {
  type        = string
  default     = "10.10.2.10"
  description = "Fixed private IP of the DB node (phase 2). APP connects to it on 5432."
}

locals {
  tags = {
    Project      = var.project
    Environment  = var.environment
    ManagedBy    = "terraform"
    PricingModel = "ec2-instance-savings-plan-3y-no-upfront"
  }
}
# ---- Amazon Bedrock (IA de StuvGraph 2) ---------------------------------------
# El nodo APP invoca Bedrock con su rol IAM (sin claves). Solo estos modelos quedan permitidos.
# Por defecto Amazon Nova Micro (solo texto, el más barato; Nova Lite si se necesita visión) (la cuenta no tiene acceso a modelos de Anthropic). Se sirve por inferencia
# entre regiones (perfil "us."), que enruta a us-east-1, us-east-2 y us-west-2.
variable "bedrock_model_ids" {
  type        = list(string)
  default     = ["amazon.nova-micro-v1:0", "amazon.nova-lite-v1:0"]
  description = "Modelos base de Bedrock que la app puede invocar. Micro = texto (AI_CHAT_MODEL, barato). Lite = visión (AI_VISION_MODEL), limitado por la API."
}

variable "bedrock_chat_regions" {
  type        = list(string)
  default     = ["us-east-1", "us-east-2", "us-west-2"]
  description = "Regiones a las que el perfil de inferencia US puede enrutar (el permiso debe cubrir el modelo base en todas)."
}

variable "bedrock_embedding_model_id" {
  type        = string
  default     = "amazon.titan-embed-text-v2:0"
  description = "Modelo de embeddings (AI_EMBEDDING_MODEL). Cambiarlo obliga a re-indexar."
}

variable "bedrock_monthly_budget_usd" {
  type        = number
  default     = 10
  description = "Tope mensual (USD) de gasto en Amazon Bedrock. Avisa por correo al 50 %, 80 % y 100 % reales y al pronóstico del 100 %."
}

# ---- Medios de StuvGraph 2 (S3 privado) ----------------------------------------
variable "media_bucket_name" {
  type        = string
  default     = ""
  description = "Bucket S3 privado de medios. Vacío = <project>-media-<environment>-<account id> (único global)."
}

variable "media_cors_origins" {
  type        = list(string)
  default     = ["https://manager.stuvvion.com", "https://cms.stuvvion.com", "https://studio.stuvvion.com"]
  description = "Orígenes del navegador que suben archivos directo a S3 con URLs prefirmadas (PUT)."
}

variable "monitored_hosts" {
  description = "Servicios que vigila el monitor externo: nombre = dominio. Cada uno responde en /actuator/health."
  type        = map(string)
  default     = {}
}

variable "monitoring_alert_email" {
  description = "Correo que recibe las alarmas del monitor externo."
  type        = string
  default     = ""
}

variable "enable_media_cdn" {
  type        = bool
  default     = false
  description = "Crea la distribución CloudFront de las imágenes públicas de StuvGraph. Tiene coste por tráfico. Después: MEDIA_CDN_URL en el .env del servidor."
}

# ---- STUV Enterprise CX -------------------------------------------------------
variable "cx_sftp_cidrs" {
  type        = map(string)
  default     = {}
  description = "Bancos que entregan archivos por SFTP a CX (puerto 2222): nombre = CIDR fijo del banco. Vacío = puerto cerrado."
  validation {
    condition     = alltrue([for c in values(var.cx_sftp_cidrs) : can(cidrhost(c, 0)) && !endswith(c, "/0")])
    error_message = "Cada valor debe ser un CIDR IPv4 del banco, como 203.0.113.10/32; nunca todo Internet."
  }
}
