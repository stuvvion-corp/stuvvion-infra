resource "aws_s3_bucket" "backups" {
  bucket = var.backup_bucket_name
  # Holds the DB backups: Terraform must never delete it.
  lifecycle { prevent_destroy = true }
}
resource "aws_s3_bucket_public_access_block" "backups" {

  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "backups" {

  bucket = aws_s3_bucket.backups.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}
resource "aws_s3_bucket_versioning" "backups" {

  bucket = aws_s3_bucket.backups.id
  versioning_configuration { status = "Enabled" }
}
resource "aws_s3_bucket_lifecycle_configuration" "backups" {

  bucket = aws_s3_bucket.backups.id
  rule {
    id     = "expire-db-backups"
    status = "Enabled"
    filter { prefix = "db/" }
    expiration { days = 30 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

# One private ECR repository per deployable image (ARM64 images).
resource "aws_ecr_repository" "app" {

  for_each             = toset(var.app_repositories)
  name                 = "${var.project}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration { scan_on_push = true }
}
resource "aws_ecr_lifecycle_policy" "app" {

  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({ rules = [{
    rulePriority = 1, description = "Keep the last 15 images",
    selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 15 },
    action       = { type = "expire" }
  }] })
}
# ---- Medios de StuvGraph 2 -----------------------------------------------------
# Privado: el navegador sube con URLs PUT prefirmadas y descarga por la API (302 a URL GET prefirmada).
locals {
  media_bucket_name = var.media_bucket_name != "" ? var.media_bucket_name : "${var.project}-media-${var.environment}-${data.aws_caller_identity.me.account_id}"
}
resource "aws_s3_bucket" "media" {
  bucket = local.media_bucket_name
  # Contiene los archivos de los clientes: Terraform nunca debe borrarlo.
  lifecycle { prevent_destroy = true }
}
resource "aws_s3_bucket_ownership_controls" "media" {
  bucket = aws_s3_bucket.media.id
  rule { object_ownership = "BucketOwnerEnforced" }
}
resource "aws_s3_bucket_public_access_block" "media" {
  bucket                  = aws_s3_bucket.media.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "media" {
  bucket = aws_s3_bucket.media.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}
resource "aws_s3_bucket_versioning" "media" {
  bucket = aws_s3_bucket.media.id
  versioning_configuration { status = "Enabled" }
}
resource "aws_s3_bucket_lifecycle_configuration" "media" {
  bucket = aws_s3_bucket.media.id
  rule {
    id     = "media-housekeeping"
    status = "Enabled"
    filter {}
    # Recuperar borrados accidentales durante 30 días; luego se liberan.
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}
resource "aws_s3_bucket_cors_configuration" "media" {
  bucket = aws_s3_bucket.media.id
  cors_rule {
    allowed_methods = ["PUT", "GET", "HEAD"]
    allowed_origins = var.media_cors_origins
    allowed_headers = ["content-type", "x-amz-server-side-encryption"]
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}
# Solo HTTPS (también para las URLs prefirmadas).
data "aws_iam_policy_document" "media_tls" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.media.arn, "${aws_s3_bucket.media.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
  # La CDN, si está activa, solo lee los archivos de StuvGraph.
  dynamic "statement" {
    for_each = var.enable_media_cdn ? [1] : []
    content {
      sid       = "AllowMediaCdnRead"
      actions   = ["s3:GetObject"]
      resources = ["${aws_s3_bucket.media.arn}/projects/*"]
      principals {
        type        = "Service"
        identifiers = ["cloudfront.amazonaws.com"]
      }
      condition {
        test     = "StringEquals"
        variable = "AWS:SourceArn"
        values   = [aws_cloudfront_distribution.media[0].arn]
      }
    }
  }
}
resource "aws_s3_bucket_policy" "media" {
  bucket     = aws_s3_bucket.media.id
  policy     = data.aws_iam_policy_document.media_tls.json
  depends_on = [aws_s3_bucket_public_access_block.media]
}
