terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.60" }
  }
  # Remote state in S3 with native S3 locking (Terraform >= 1.10): no DynamoDB table needed.
  # The bucket is created once by hand (README-infra-terraform.md, step 2); then: terraform init -migrate-state
  backend "s3" {
    bucket       = "stuvvion-tfstate"
    key          = "aws_cloud/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = "us-east-1"
  default_tags { tags = local.tags }
}
