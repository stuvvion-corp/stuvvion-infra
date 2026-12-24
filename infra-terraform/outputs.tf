output "enable_db_node" { value = var.enable_db_node }
output "app_instance_id" { value = aws_instance.app.id }
output "app_public_ip" { value = aws_eip.app.public_ip }
output "db_instance_id" { value = one(aws_instance.db[*].id) }
output "db_private_ip" {
  description = "Phase 2: PostgreSQL address for the APP node (DB_HOST). Phase 1: null (PostgreSQL runs on the APP node)."
  value       = var.enable_db_node ? var.db_private_ip : null
}
output "db_public_ip" {
  description = "Phase 2, outbound admin tasks only; the DB accepts nothing from the Internet."
  value       = one(aws_eip.db[*].public_ip)
}
output "ecr_registry" { value = "${data.aws_caller_identity.me.account_id}.dkr.ecr.us-east-1.amazonaws.com" }
output "ecr_repositories" { value = { for k, r in aws_ecr_repository.app : k => r.repository_url } }
output "github_deploy_role_arn" { value = aws_iam_role.github_deploy.arn }
output "backups_bucket" { value = aws_s3_bucket.backups.id }
output "media_bucket" { value = aws_s3_bucket.media.id }
output "dns_records_to_create" {
  value = {
    "api.<domain>      A" = aws_eip.app.public_ip
    "shop.<domain>     A" = aws_eip.app.public_ip
    "cms.<domain>      A" = aws_eip.app.public_ip
    "manager.<domain>  A" = aws_eip.app.public_ip
  }
}
output "media_cdn_url" { value = var.enable_media_cdn ? "https://${aws_cloudfront_distribution.media[0].domain_name}" : "" }
