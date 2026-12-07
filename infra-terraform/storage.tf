resource "aws_s3_bucket" "backups" {
  provider = aws.use1
  bucket   = var.backup_bucket_name
}
resource "aws_s3_bucket_public_access_block" "backups" {
  provider                = aws.use1
  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "backups" {
  provider = aws.use1
  bucket   = aws_s3_bucket.backups.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}
resource "aws_s3_bucket_versioning" "backups" {
  provider = aws.use1
  bucket   = aws_s3_bucket.backups.id
  versioning_configuration { status = "Enabled" }
}
resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  provider = aws.use1
  bucket   = aws_s3_bucket.backups.id
  rule {
    id     = "expire-db-backups"
    status = "Enabled"
    filter { prefix = "db/" }
    expiration { days = 30 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
  rule {
    id     = "expire-artifacts"
    status = "Enabled"
    filter { prefix = "artifacts/" }
    expiration { days = 14 }
    noncurrent_version_expiration { noncurrent_days = 7 }
  }
}

# One private ECR repository per deployable image (ARM64 images).
resource "aws_ecr_repository" "app" {
  provider             = aws.use1
  for_each             = toset(var.app_repositories)
  name                 = "${var.project}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration { scan_on_push = true }
}
resource "aws_ecr_lifecycle_policy" "app" {
  provider   = aws.use1
  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({ rules = [{
    rulePriority = 1, description = "Keep the last 15 images",
    selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 15 },
    action       = { type = "expire" }
  }] })
}
