
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "simpletimeservice"
      ManagedBy = "terraform"
      Purpose   = "terraform-state-backend"
    }
  }
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "bucket_name" {
  description = "S3 bucket name for Terraform state (must be globally unique)"
  type        = string
  default     = "simpletimeservice-tfstate"
}

# -------------------------------------------------------
# S3 Bucket for Terraform State
# -------------------------------------------------------
resource "aws_s3_bucket" "tfstate" {
  bucket = var.bucket_name

  # Prevent accidental deletion of state bucket
  # lifecycle {
  #   prevent_destroy = true
  # }

  tags = { Name = var.bucket_name }
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Encrypt state at rest
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# -------------------------------------------------------
# Outputs
# -------------------------------------------------------
output "bucket_name" {
  description = "S3 bucket name for Terraform backend config"
  value       = aws_s3_bucket.tfstate.id
}

output "bucket_arn" {
  description = "S3 bucket ARN"
  value       = aws_s3_bucket.tfstate.arn
}

output "next_steps" {
  description = "Instructions for configuring the main Terraform backend"
  value       = "Bucket created. Now run: cd ../  &&  terraform init -migrate-state"
}
