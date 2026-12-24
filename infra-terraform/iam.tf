# Shared instance role: SSM Session Manager + backups bucket + ECR pull. No SSH keys anywhere.
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}
resource "aws_iam_role" "node" {

  name               = "${var.project}-node-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}
resource "aws_iam_role_policy_attachment" "ssm" {

  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
resource "aws_iam_role_policy_attachment" "ecr_ro" {

  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}
data "aws_iam_policy_document" "s3_backups" {
  statement {
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.backups.arn}/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.backups.arn]
  }
}
resource "aws_iam_role_policy" "s3_backups" {

  name   = "backups-bucket"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.s3_backups.json
}
# Bedrock (StuvGraph 2): solo invocar, solo los modelos configurados. Sin permisos de administración ni de Marketplace:
# el acceso a los modelos se habilita una vez desde la consola (ver servidor-app/STUVGRAPH-API-DESPLIEGUE.md, paso 4).
data "aws_iam_policy_document" "bedrock_invoke" {
  statement {
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = concat(
      [for m in var.bedrock_model_ids : "arn:aws:bedrock:us-east-1:${data.aws_caller_identity.me.account_id}:inference-profile/us.${m}"],
      flatten([for m in var.bedrock_model_ids : [for r in var.bedrock_chat_regions : "arn:aws:bedrock:${r}::foundation-model/${m}"]]),
      ["arn:aws:bedrock:us-east-1::foundation-model/${var.bedrock_embedding_model_id}"],
    )
  }
}
resource "aws_iam_role_policy" "bedrock_invoke" {

  name   = "bedrock-invoke"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.bedrock_invoke.json
}
# Medios: StuvGraph 2 usa `projects/` (URLs firmadas, verificar y borrar) y StuvCommerce `commerce/` (guardar y leer fotos). Nada más.
data "aws_iam_policy_document" "s3_media" {
  statement {
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.media.arn}/projects/*"]
  }
  statement {
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.media.arn}/commerce/*"]
  }
  # Sin ListBucket, S3 responde 403 (no 404) al HEAD de un objeto inexistente.
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.media.arn]
  }
}
resource "aws_iam_role_policy" "s3_media" {
  role   = aws_iam_role.node.id
  name   = "s3-media"
  policy = data.aws_iam_policy_document.s3_media.json
}
resource "aws_iam_instance_profile" "node" {

  name = "${var.project}-node-profile"
  role = aws_iam_role.node.name
}

# ---- GitHub Actions OIDC: CI pushes images to ECR and triggers SSM deploys (no long-lived keys) ----
resource "aws_iam_openid_connect_provider" "github" {

  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}
data "aws_iam_policy_document" "gh_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Only tag pushes (v*) can assume the role. Used by ci-cd/.github/workflows/deploy-api.yml.
    # Empty backend repos are listed so they can deploy later without editing IAM again.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [for r, id in var.github_repositories : "repo:${split("/", r)[0]}@${var.github_owner_id}/${split("/", r)[1]}@${id}:ref:refs/tags/v*"]
    }
  }
}
resource "aws_iam_role" "github_deploy" {

  name               = "${var.project}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.gh_assume.json
}
data "aws_iam_policy_document" "gh_perms" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions   = ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [for r in aws_ecr_repository.app : r.arn]
  }
  statement {
    actions   = ["ssm:SendCommand"]
    resources = [aws_instance.app.arn, "arn:aws:ssm:us-east-1::document/AWS-RunShellScript"]
  }
  statement {
    actions   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
    resources = ["*"]
  }
}
resource "aws_iam_role_policy" "gh" {

  name   = "deploy"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.gh_perms.json
}
# Secretos en SSM Parameter Store: el nodo APP solo LEE los parámetros bajo /stuvvion/<entorno>/ (render-env.sh los descarga a tmpfs).
# SecureString con la clave gestionada aws/ssm: su política de clave ya permite descifrar a las identidades de la cuenta vía SSM.
data "aws_iam_policy_document" "ssm_secrets_read" {
  statement {
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = ["arn:aws:ssm:us-east-1:${data.aws_caller_identity.me.account_id}:parameter/stuvvion/${var.environment}/*"]
  }
}
resource "aws_iam_role_policy" "ssm_secrets_read" {
  name   = "ssm-secrets-read"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.ssm_secrets_read.json
}
