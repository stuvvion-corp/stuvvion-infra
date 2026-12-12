terraform {
  required_version = ">= 1.10" # use_lockfile (S3 native locking) needs 1.10+
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.60" }
  }
  # Remote state. The bucket is created once by hand (README-infra-terraform.md, "Estado remoto"),
  # then `terraform init -migrate-state` moves the local state into it. Locking uses S3 itself (no DynamoDB).
  backend "s3" {
    bucket       = "stuvvion-tfstate"
    key          = "aws_cloud/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags { tags = local.tags }
}
