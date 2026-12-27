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
  api_name = "terrable-floci-timeout-test"
}

module "subject" {
  source = "../../../.."

  api_name                    = local.api_name
  build_directory             = "/state/build"
  deployment_grouping_enabled = false
  timeout                     = 3

  handlers = {
    Override = {
      source  = "/state/src/Slow.ts"
      http    = { GET = "/" }
      timeout = 2
      runtime = "nodejs22.x"
    }
    Global = {
      source = "/state/src/Slow.ts"
      http   = { POST = "/" }
    }
  }
}

output "api_id" {
  value = module.subject.api_id
}

output "override_function_name" {
  value = "${local.api_name}-Override"
}

output "global_function_name" {
  value = "${local.api_name}-Global"
}
