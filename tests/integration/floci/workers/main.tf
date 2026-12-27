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
    apigatewayv2     = "http://floci:4566"
    cloudwatchevents = "http://floci:4566"
    cloudwatchlogs   = "http://floci:4566"
    iam              = "http://floci:4566"
    lambda           = "http://floci:4566"
    sqs              = "http://floci:4566"
  }
}

variable "root_source" { type = string }

variable "root_include" {
  type    = set(string)
  default = null
}

module "subject" {
  source                      = "../../../.."
  api_name                    = "terrable-floci-worker"
  build_directory             = "/state/build"
  deployment_grouping_enabled = false
  handlers = {
    Worker = {
      source                = var.root_source
      include               = var.root_include
      timeout               = 15
      environment_variables = { FIXTURE = "workers" }
      sqs                   = { jobs = {} }
    }
  }
  schedules = {
    tick = { handler = "Worker", expression = "rate(1 minute)", input = jsonencode({ marker = "scheduled-payload" }) }
  }
}

output "api_id" { value = module.subject.api_id }
output "queue_url" { value = module.subject.sqs.Worker.jobs.queue_url }
output "mapping_id" { value = module.subject.sqs.Worker.jobs.event_source_mapping_id }
