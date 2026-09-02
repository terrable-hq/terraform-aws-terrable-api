terraform {
  required_version = ">= 1.15.0, < 2.0.0"

  backend "local" {
    path = "/state/terraform.tfstate"
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  access_key = "test"
  secret_key = "test"

  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true

  endpoints {
    apigateway     = "http://floci:4566"
    apigatewayv2   = "http://floci:4566"
    cloudwatchlogs = "http://floci:4566"
    iam            = "http://floci:4566"
    lambda         = "http://floci:4566"
  }
}

locals {
  api_name = "terrable-floci-iam-test"
}

variable "global_environment_value" {
  type    = string
  default = "initial"
}

resource "aws_iam_policy" "global" {
  name = "${local.api_name}-global"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "ssm:GetParameter"
      Resource = "*"
    }]
  })
}

resource "aws_iam_policy" "one" {
  name = "${local.api_name}-one"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "dynamodb:GetItem"
      Resource = "*"
    }]
  })
}

resource "aws_iam_policy" "two" {
  name = "${local.api_name}-two"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sqs:ReceiveMessage"
      Resource = "*"
    }]
  })
}

module "subject" {
  source = "../../../.."

  api_name                    = local.api_name
  build_directory             = "/state/build"
  deployment_grouping_enabled = false

  global_policies = {
    GlobalManaged = aws_iam_policy.global.arn
  }
  global_inline_policies = {
    GlobalInline = jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect = "Allow"
        Action = [
          "iam:SimulatePrincipalPolicy",
          "secretsmanager:GetSecretValue",
        ]
        Resource = "*"
      }]
    })
  }
  global_environment_variables = {
    GLOBAL_ONLY = var.global_environment_value
    OVERRIDDEN  = "global"
  }

  handlers = {
    One = {
      source = "./handler.js"
      http   = { GET = "/" }
      policies = {
        OneManaged = aws_iam_policy.one.arn
      }
      inline_policies = {
        OneInline = jsonencode({
          Version = "2012-10-17"
          Statement = [{
            Effect   = "Allow"
            Action   = "kms:Decrypt"
            Resource = "*"
          }]
        })
      }
      environment_variables = {
        HANDLER_ONLY = "one"
        OVERRIDDEN   = "one"
      }
    }

    Two = {
      source = "./handler.js"
      http   = { POST = "/" }
      policies = {
        TwoManaged = aws_iam_policy.two.arn
      }
      environment_variables = {
        HANDLER_ONLY = "two"
      }
    }

    Combined = {
      source = "./handler.js"
      http   = { PUT = "/" }
      policies = {
        DuplicateGlobal = aws_iam_policy.global.arn
        OneManaged      = aws_iam_policy.one.arn
        TwoManaged      = aws_iam_policy.two.arn
      }
      inline_policies = {
        CombinedInline = jsonencode({
          Version = "2012-10-17"
          Statement = [{
            Effect   = "Allow"
            Action   = "sns:Publish"
            Resource = "*"
          }]
        })
      }
      environment_variables = {
        HANDLER_ONLY = "combined"
        OVERRIDDEN   = "combined"
      }
    }
  }
}

output "api_id" {
  value = module.subject.api_id
}

output "one_role_name" {
  value = "${local.api_name}-One"
}

output "two_role_name" {
  value = "${local.api_name}-Two"
}

output "combined_role_name" {
  value = "${local.api_name}-Combined"
}

output "one_managed_policy_arns" {
  value = join(",", sort([aws_iam_policy.global.arn, aws_iam_policy.one.arn]))
}

output "two_managed_policy_arns" {
  value = join(",", sort([aws_iam_policy.global.arn, aws_iam_policy.two.arn]))
}

output "combined_managed_policy_arns" {
  value = join(",", sort([aws_iam_policy.global.arn, aws_iam_policy.one.arn, aws_iam_policy.two.arn]))
}

output "one_inline_policy_names" {
  value = "GlobalInline,OneInline,logs"
}

output "two_inline_policy_names" {
  value = "GlobalInline,logs"
}

output "combined_inline_policy_names" {
  value = "CombinedInline,GlobalInline,logs"
}
