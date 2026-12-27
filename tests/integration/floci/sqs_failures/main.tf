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
    sqs            = "http://floci:4566"
  }
}
module "subject" {
  source                      = "../../../.."
  api_name                    = "terrable-floci-failures"
  build_directory             = "/state/build"
  deployment_grouping_enabled = false
  handlers = {
    Worker = {
      source                = "./Worker.ts"
      environment_variables = { FIXTURE = "sqs-failures" }
      sqs = {
        jobs = {
          managed                    = true
          batch_size                 = 2
          visibility_timeout_seconds = 5
          max_receive_count          = 2
          report_batch_item_failures = true
        }
      }
    }
  }
}
output "api_id" { value = module.subject.api_id }
output "mapping_id" { value = module.subject.sqs.Worker.jobs.event_source_mapping_id }
output "queue_url" { value = module.subject.sqs.Worker.jobs.queue_url }
output "dlq_url" { value = module.subject.sqs.Worker.jobs.dead_letter_queue.url }
output "logs" { value = module.subject.handlers.Worker.log_group_name }
