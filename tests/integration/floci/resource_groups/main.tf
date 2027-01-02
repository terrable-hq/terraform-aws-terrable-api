terraform {
  required_version = ">= 1.15.0, < 2.0.0"
  backend "local" { path = "/state/terraform.tfstate" }
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0" }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  endpoints {
    apigatewayv2   = "http://floci:4566"
    cloudwatchlogs = "http://floci:4566"
    iam            = "http://floci:4566"
    lambda         = "http://floci:4566"
    resourcegroups = "http://floci:4566"
  }
}

module "subject" {
  source          = "../../../.."
  api_name        = "Floci-Grouping"
  build_directory = "/state/build"
  tags            = { Environment = "test" }
  handlers = {
    Echo = {
      source                = "./Echo.js"
      environment_variables = { FIXTURE = "grouping" }
      http                  = { GET = "/" }
    }
  }
}

output "api_id" { value = module.subject.api_id }
output "resource_group_name" { value = module.subject.resource_group_name }
output "resource_group_arn" { value = module.subject.resource_group_arn }
output "function_arn" { value = module.subject.handlers.Echo.function_arn }
output "log_group_arn" { value = module.subject.handlers.Echo.log_group_arn }
