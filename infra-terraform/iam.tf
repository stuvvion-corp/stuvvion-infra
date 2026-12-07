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
  provider           = aws.use1
  name               = "${var.project}-node-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}
resource "aws_iam_role_policy_attachment" "ssm" {
  provider   = aws.use1
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
resource "aws_iam_role_policy_attachment" "ecr_ro" {
  provider   = aws.use1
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
  provider = aws.use1
  name     = "backups-bucket"
  role     = aws_iam_role.node.id
  policy   = data.aws_iam_policy_document.s3_backups.json
}
resource "aws_iam_instance_profile" "node" {
  provider = aws.use1
  name     = "${var.project}-node-profile"
  role     = aws_iam_role.node.name
}

# ---- GitHub Actions OIDC: CI pushes images to ECR and triggers SSM deploys (no long-lived keys) ----
resource "aws_iam_openid_connect_provider" "github" {
  provider        = aws.use1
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
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [for r in var.github_repositories : "repo:${r}:*"]
    }
  }
}
resource "aws_iam_role" "github_deploy" {
  provider           = aws.use1
  name               = "${var.project}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.gh_assume.json
}
data "aws_iam_policy_document" "gh_perms" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [for r in aws_ecr_repository.app : r.arn]
  }
  statement {
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ssm:*::document/AWS-RunShellScript", "arn:aws:ec2:*:${data.aws_caller_identity.me.account_id}:instance/*"]
  }
  statement {
    actions   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
    resources = ["*"]
  }
  statement {
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.backups.arn}/artifacts/*"]
  }
}
resource "aws_iam_role_policy" "gh" {
  provider = aws.use1
  name     = "deploy"
  role     = aws_iam_role.github_deploy.id
  policy   = data.aws_iam_policy_document.gh_perms.json
}
