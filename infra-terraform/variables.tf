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
  description = "E-mail that receives the 4 AWS Budgets alerts."
}
variable "credit_budget_usd" {
  type    = number
  default = 200
}
variable "budget_thresholds_usd" {
  type    = list(number)
  default = [40, 80, 150, 185]
}
variable "github_repositories" {
  type        = list(string)
  description = "GitHub repos (owner/name) allowed to deploy through OIDC: infra, management, stuvcommerce, stuvgraph-cms, manager web, website."
}
variable "app_repositories" {
  type        = list(string)
  default     = ["management-api", "stuvcommerce-api", "stuvgraph-cms"]
  description = "ECR repositories (one per deployable image)."
}
variable "node1_instance_type" {
  type    = string
  default = "t4g.small"
}
variable "node2_instance_type" {
  type    = string
  default = "t4g.small"
}
variable "node3_instance_type" {
  type    = string
  default = "t4g.micro"
}
variable "admin_cidrs" {
  type        = list(string)
  default     = []
  description = "Optional CIDRs allowed on 443 of origins for debugging. Leave empty: origins only accept the gateway. Port 22 is NEVER opened."
}
variable "enable_pg_replica_access" {
  type        = bool
  default     = false
  description = "Open 5432 on node 1 to node 2 only (streaming replica of the management DB)."
}
locals {
  tags = { Project = var.project, Environment = var.environment, ManagedBy = "terraform" }
}
