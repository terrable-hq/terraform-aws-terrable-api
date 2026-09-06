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
    apigateway       = "http://floci:4566"
    apigatewayv2     = "http://floci:4566"
    cloudwatchlogs   = "http://floci:4566"
    cloudwatchevents = "http://floci:4566"
    iam              = "http://floci:4566"
    lambda           = "http://floci:4566"
  }
}

variable "remove_schedules" {
  type    = bool
  default = false
}
module "subject" {
  source                      = "../../../.."
  api_name                    = "terrable-floci-schedules"
  build_directory             = "/state/build"
  deployment_grouping_enabled = false
  handlers = {
    Worker = {
      source = "./Worker.ts"
      # Floci returns environment {} for an omitted block, causing unrelated drift.
      environment_variables = { FIXTURE = "schedules" }
    }
  }
  schedules = var.remove_schedules ? {} : {
    frequent = { handler = "Worker", expression = "rate(1 minute)", input = jsonencode({ marker = "scheduled-payload" }) }
    daily    = { handler = "Worker", expression = "cron(0 12 * * ? *)", enabled = false }
  }
}
output "api_id" { value = module.subject.api_id }
output "frequent_rule" { value = try(module.subject.schedule_rule_names["frequent"], null) }
output "daily_rule" { value = try(module.subject.schedule_rule_names["daily"], null) }
