terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "eu-central-1"
}

data "aws_caller_identity" "me" {}

variable "email" {
  type    = string
  default = "tonipashkulov@gmail.com"
}

resource "aws_cognito_user_pool" "probe" {
  name                     = "probe-pool"
  auto_verified_attributes = ["email"]

  admin_create_user_config {
    allow_admin_create_user_only = true
  }
}

resource "aws_cognito_user_pool_client" "probe" {
  name         = "probe-client"
  user_pool_id = aws_cognito_user_pool.probe.id
  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]
}

resource "aws_cognito_user_group" "probe" {
  name         = "hr"
  user_pool_id = aws_cognito_user_pool.probe.id
}

resource "aws_ecr_repository" "probe" {
  name         = "probe-repo"
  force_delete = true
}

resource "aws_ebs_volume" "probe" {
  availability_zone = "eu-central-1a"
  size              = 1
  type              = "gp3"
  encrypted         = true
}

resource "aws_s3_bucket" "probe" {
  bucket        = "probe-${data.aws_caller_identity.me.account_id}-cs3"
  force_destroy = true
}

resource "aws_s3_bucket_lifecycle_configuration" "probe" {
  bucket = aws_s3_bucket.probe.id

  rule {
    id     = "archive-logs"
    status = "Enabled"

    filter {
      prefix = "logs/"
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    expiration {
      days = 365
    }
  }
}

resource "aws_budgets_budget" "probe" {
  name         = "probe-budget"
  budget_type  = "COST"
  limit_amount = "20"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.email]
  }
}

resource "aws_iam_role" "ssm_hybrid" {
  name = "probe-ssm-hybrid"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ssm.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_hybrid" {
  role       = aws_iam_role.ssm_hybrid.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_ssm_activation" "probe" {
  name               = "probe-activation"
  iam_role           = aws_iam_role.ssm_hybrid.id
  registration_limit = 1
  depends_on         = [aws_iam_role_policy_attachment.ssm_hybrid]
}