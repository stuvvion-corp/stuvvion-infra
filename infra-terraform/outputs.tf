output "node1_instance_id" { value = module.node1.instance_id }
output "node2_instance_id" { value = module.node2.instance_id }
output "node3_instance_id" { value = module.node3.instance_id }
output "node1_public_ip" { value = module.node1.public_ip }
output "node2_public_ip" { value = module.node2.public_ip }
output "node3_public_ip" { value = module.node3.public_ip }
output "ecr_registry" { value = "${data.aws_caller_identity.me.account_id}.dkr.ecr.us-east-1.amazonaws.com" }
output "ecr_repositories" { value = { for k, r in aws_ecr_repository.app : k => r.repository_url } }
output "github_deploy_role_arn" { value = aws_iam_role.github_deploy.arn }
output "backups_bucket" { value = aws_s3_bucket.backups.id }
output "dns_records_to_create" {
  value = {
    "api.<domain>      A" = module.node3.public_ip
    "commerce.<domain> A" = module.node3.public_ip
    "cms.<domain>      A" = module.node3.public_ip
    "manager.<domain>  A" = module.node3.public_ip
    "www.<domain>      A" = module.node3.public_ip
  }
}
