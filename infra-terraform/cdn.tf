# ---- CDN de las imágenes públicas de StuvGraph (opcional) ---------------------
# CloudFront lee `projects/*` del bucket de medios, que sigue privado (Origin Access Control).
# Usa el dominio *.cloudfront.net: no toca el DNS. Apagada por defecto.
data "aws_cloudfront_cache_policy" "optimized" {
  count = var.enable_media_cdn ? 1 : 0
  name  = "Managed-CachingOptimized"
}
data "aws_cloudfront_response_headers_policy" "cors_security" {
  count = var.enable_media_cdn ? 1 : 0
  name  = "Managed-CORS-with-preflight-and-SecurityHeadersPolicy"
}
resource "aws_cloudfront_origin_access_control" "media" {
  count                             = var.enable_media_cdn ? 1 : 0
  name                              = "${var.project}-media-${var.environment}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}
resource "aws_cloudfront_distribution" "media" {
  count           = var.enable_media_cdn ? 1 : 0
  enabled         = true
  comment         = "${var.project} ${var.environment}: medios publicos"
  price_class     = "PriceClass_100"
  http_version    = "http2and3"
  is_ipv6_enabled = true

  origin {
    origin_id                = "media"
    domain_name              = aws_s3_bucket.media.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.media[0].id
  }
  default_cache_behavior {
    target_origin_id           = "media"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized[0].id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.cors_security[0].id
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true }
}
