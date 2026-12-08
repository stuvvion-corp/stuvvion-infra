data "aws_caller_identity" "me" {}

locals {
  bootstrap_prefix = "bootstrap"
  user_data        = <<-EOT
    #!/bin/bash
    # Bootstrap: install AWS CLI, fetch the OS script from S3 and run it (idempotent).
    set -euo pipefail
    snap install aws-cli --classic
    aws s3 cp s3://${var.backup_bucket_name}/${local.bootstrap_prefix}/setup-os-swap-logs.sh /root/setup-os-swap-logs.sh --region us-east-1
    bash /root/setup-os-swap-logs.sh --docker-user ubuntu
  EOT
}

# Uploads the OS script so user-data can fetch it (no Git access needed on first boot).
resource "aws_s3_object" "setup_script" {
  bucket = aws_s3_bucket.backups.id
  key    = "${local.bootstrap_prefix}/setup-os-swap-logs.sh"
  source = "${path.module}/../comun/setup-os-swap-logs.sh"
  etag   = filemd5("${path.module}/../comun/setup-os-swap-logs.sh")
}
