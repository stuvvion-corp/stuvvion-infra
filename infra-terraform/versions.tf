terraform {
  required_version = ">= 1.7"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.60" }
  }
  # Remote state: create the bucket/table once by hand (see README-infra-terraform.md, step 2) and uncomment.
  # backend "s3" {
  #   bucket         = "stuvvion-tfstate"
  #   key            = "aws_cloud/terraform.tfstate"
  #   region         = "us-east-1"
  #   dynamodb_table = "stuvvion-tfstate-lock"
  #   encrypt        = true
  # }
}

provider "aws" {
  alias  = "use1"
  region = "us-east-1"
  default_tags { tags = local.tags }
}
provider "aws" {
  alias  = "use2"
  region = "us-east-2"
  default_tags { tags = local.tags }
}
provider "aws" {
  alias  = "usw2"
  region = "us-west-2"
  default_tags { tags = local.tags }
}
