# ------------------------------------------------------------------------------
# versions.tf — Terraform / Provider 버전 고정
# ------------------------------------------------------------------------------
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # 실무에서는 팀 협업을 위해 S3 + DynamoDB Lock 원격 백엔드를 사용합니다.
  # 본 과제는 실행 검증 없이 코드만 제출하므로 주석으로 명시합니다.
  # backend "s3" {
  #   bucket         = "game-log-tfstate"
  #   key            = "log-pipeline/terraform.tfstate"
  #   region         = "ap-northeast-2"
  #   dynamodb_table = "terraform-lock"
  #   encrypt        = true
  # }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
