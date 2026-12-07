data "aws_caller_identity" "me" {}

locals {
  bootstrap_prefix = "bootstrap"
  user_data = <<-EOT
    #!/bin/bash
    # Bootstrap: install AWS CLI, fetch the OS hardening script from S3 and run it (idempotent).
    set -euo pipefail
    snap install aws-cli --classic
    aws s3 cp s3://${var.backup_bucket_name}/${local.bootstrap_prefix}/setup-os-swap-logs.sh /root/setup-os-swap-logs.sh --region us-east-1
    bash /root/setup-os-swap-logs.sh --docker-user ubuntu
  EOT
}

# ---- Node 1 · Core (management API + PostgreSQL + Redis) ----
module "node1" {
  source           = "./modules/node"
  providers        = { aws = aws.use1 }
  name             = "${var.project}-node1-core"
  instance_type    = var.node1_instance_type
  volume_gb        = 30
  vpc_cidr         = "10.10.0.0/16"
  instance_profile = aws_iam_instance_profile.node.name
  user_data        = local.user_data
  ingress = concat(
    [
      { port = 443, cidrs = ["${module.node3.public_ip}/32"], description = "HTTPS from the gateway only" },
      { port = 80, cidrs = ["${module.node3.public_ip}/32"], description = "HTTP-01 / health from the gateway" },
    ],
    length(var.admin_cidrs) > 0 ? [{ port = 443, cidrs = var.admin_cidrs, description = "Admin debug (optional)" }] : [],
    var.enable_pg_replica_access ? [{ port = 5432, cidrs = ["${module.node2.public_ip}/32"], description = "PostgreSQL replica from node 2 (TLS required)" }] : [],
  )
  depends_on = [aws_s3_object.setup_script]
}

# ---- Node 2 · Apps (StuvCommerce + StuvGraph CMS, failover of management API) ----
module "node2" {
  source           = "./modules/node"
  providers        = { aws = aws.use2 }
  name             = "${var.project}-node2-apps"
  instance_type    = var.node2_instance_type
  volume_gb        = 30
  vpc_cidr         = "10.20.0.0/16"
  instance_profile = aws_iam_instance_profile.node.name
  user_data        = local.user_data
  ingress = concat(
    [
      { port = 443, cidrs = ["${module.node3.public_ip}/32"], description = "HTTPS from the gateway only" },
      { port = 80, cidrs = ["${module.node3.public_ip}/32"], description = "HTTP from the gateway" },
    ],
    length(var.admin_cidrs) > 0 ? [{ port = 443, cidrs = var.admin_cidrs, description = "Admin debug (optional)" }] : [],
  )
  depends_on = [aws_s3_object.setup_script]
}

# ---- Node 3 · Gateway (public entry, TLS, static front-ends, Uptime Kuma) ----
module "node3" {
  source           = "./modules/node"
  providers        = { aws = aws.usw2 }
  name             = "${var.project}-node3-gateway"
  instance_type    = var.node3_instance_type
  volume_gb        = 20
  vpc_cidr         = "10.30.0.0/16"
  instance_profile = aws_iam_instance_profile.node.name
  user_data        = local.user_data
  ingress = [
    { port = 80, cidrs = ["0.0.0.0/0"], description = "HTTP (ACME + redirect)" },
    { port = 443, cidrs = ["0.0.0.0/0"], description = "HTTPS public" },
  ]
  depends_on = [aws_s3_object.setup_script]
}

# Uploads the hardening script so that user-data can fetch it (no Git access needed on first boot).
resource "aws_s3_object" "setup_script" {
  provider = aws.use1
  bucket   = aws_s3_bucket.backups.id
  key      = "${local.bootstrap_prefix}/setup-os-swap-logs.sh"
  source   = "${path.module}/../comun/setup-os-swap-logs.sh"
  etag     = filemd5("${path.module}/../comun/setup-os-swap-logs.sh")
}
