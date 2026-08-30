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
}

module "subject_v1" {
  source = "../../../.."

  api_name        = "terrable-floci-v1-test"
  api_gateway_v1  = {}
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

output "v1_api_id" {
  value = module.subject_v1.api_id
}
