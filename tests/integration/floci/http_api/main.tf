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

module "subject" {
  source = "../../../.."

  api_name = "terrable-floci-test"

  cors = {
    allow_origins     = ["https://app.example"]
    allow_methods     = ["GET", "POST", "PUT", "OPTIONS"]
    allow_headers     = ["content-type", "x-request-id"]
    expose_headers    = ["x-request-id"]
    allow_credentials = true
    max_age           = 7200
  }

  # Floci does not implement Resource Groups or persist all service tags.
  deployment_grouping_enabled = false

  build_directory = "/state/build"
  handlers = {
    TestHandler = {
      source = "/state/src/Echo.ts"
      http = {
        GET  = "/"
        POST = "/"
        PUT  = "/"
      }
    }
  }
}

output "api_id" {
  value = module.subject.api_id
}

output "api_endpoint" {
  value = module.subject.api_endpoint
}

output "execution_arn" {
  value = module.subject.execution_arn
}
