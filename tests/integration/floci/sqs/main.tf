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
resource "aws_sqs_queue" "existing" {
  name                       = "terrable-floci-sqs-existing"
  visibility_timeout_seconds = 30
}
module "subject" {
  source                      = "../../../.."
  api_name                    = "terrable-floci-sqs"
  build_directory             = "/state/build"
  deployment_grouping_enabled = false
  handlers = {
    Worker = {
      source                = "/state/src/Worker.ts"
      environment_variables = { FIXTURE = "sqs" }
    }
  }
  sqs_triggers = {
    Managed  = { handler = "Worker", queue = {}, report_batch_item_failures = true }
    Existing = { handler = "Worker", queue_arn = aws_sqs_queue.existing.arn, batch_size = 1 }
  }
}
output "api_id" { value = module.subject.api_id }
output "queue_urls" { value = [module.subject.sqs_queue_urls["Managed"], aws_sqs_queue.existing.url] }
output "queue_arns" { value = module.subject.sqs_queue_arns }
output "mapping_ids" { value = module.subject.sqs_event_source_mapping_ids }
