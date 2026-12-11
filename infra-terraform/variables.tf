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
  # management-api, stuvcommerce-api y stuvgraph-cms coinciden con servidor-app/docker-compose.yml y deploy-api.yml.
  # einvoicing-api, stuverp-api y manager-api aún no tienen servicio en compose: pendiente.
  # stuvvion-infra no genera imagen, por eso no aparece aquí.
  default     = ["management-api", "stuvcommerce-api", "stuvgraph-cms", "einvoicing-api", "stuverp-api", "manager-web"]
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