data "aws_ssm_parameter" "ubuntu_arm64" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

# ---- APP node. Phase 1: runs everything (t4g.large). Phase 2: apps, Nginx and Redis (t4g.medium). ----
# Changing instance_type stops and starts the instance (~2 min); the Elastic IP is kept.
resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.ubuntu_arm64.value
  instance_type          = var.app_instance_type
  subnet_id              = aws_subnet.app.id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.node.name
  user_data              = local.user_data
  monitoring             = false
  metadata_options {
    http_tokens = "required"
    # 2 = containers can reach IMDSv2. Needed: graph-api (stuvgraph-api) uses the node role for Bedrock and the
    # media bucket, with no static keys. Consequence: every container can obtain the node-role credentials, so keep
    # that role minimal. The DB node keeps 1 (nothing there needs AWS from Docker).
    http_put_response_hop_limit = 2
  }
  root_block_device {
    volume_type = "gp3"
    volume_size = var.app_volume_gb
    encrypted   = true
  }
  tags = { Name = "${var.project}-app" }
  # prevent_destroy: in phase 1 PostgreSQL lives on this root volume. Terraform refuses any plan that would
  # destroy or replace this instance; remove the flag consciously only after a verified backup.
  lifecycle {
    ignore_changes  = [ami, user_data]
    prevent_destroy = true
  }
  depends_on = [aws_s3_object.setup_script]
}

resource "aws_eip" "app" {
  domain = "vpc"
  tags   = { Name = "${var.project}-app-eip" }
}

resource "aws_eip_association" "app" {
  instance_id   = aws_instance.app.id
  allocation_id = aws_eip.app.id
}

# ---- DB node (phase 2 only): PostgreSQL 17 (management, stuvcommerce, stuvgraph), Uptime Kuma ----
# prevent_destroy: terraform refuses to destroy this node (and its data) by accident.
resource "aws_instance" "db" {
  count                  = var.enable_db_node ? 1 : 0
  ami                    = data.aws_ssm_parameter.ubuntu_arm64.value
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.db.id
  private_ip             = var.db_private_ip
  vpc_security_group_ids = [aws_security_group.db.id]
  iam_instance_profile   = aws_iam_instance_profile.node.name
  user_data              = local.user_data
  monitoring             = false
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1 # DB node: containers cannot reach IMDS
  }
  root_block_device {
    volume_type = "gp3"
    volume_size = var.db_volume_gb
    encrypted   = true
  }
  tags = { Name = "${var.project}-db" }
  lifecycle {
    ignore_changes  = [ami, user_data]
    prevent_destroy = true
  }
  depends_on = [aws_s3_object.setup_script]
}

resource "aws_eip" "db" {
  count  = var.enable_db_node ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${var.project}-db-eip" }
}

resource "aws_eip_association" "db" {
  count         = var.enable_db_node ? 1 : 0
  instance_id   = aws_instance.db[0].id
  allocation_id = aws_eip.db[0].id
}
