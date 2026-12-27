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

variable "phase" {
  type    = string
  default = "active"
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
      http                  = { GET = "/worker" }
      sqs = merge(
        {
          orders = { max_receive_count = 5, report_batch_item_failures = true }
          ordered = {
            managed                     = true
            fifo_queue                  = true
            content_based_deduplication = true
            deduplication_scope         = "messageGroup"
            fifo_throughput_limit       = "perMessageGroupId"
            max_receive_count           = 5
            batch_size                  = 1
            enabled                     = var.phase != "paused"
          }
        },
        var.phase == "detached" ? {} : {
          refunds = {
            managed    = false
            queue_arn  = aws_sqs_queue.existing.arn
            batch_size = 1
            enabled    = var.phase == "active"
          }
        }
      )
    }
  }
}
output "api_id" { value = module.subject.api_id }
output "sqs" { value = module.subject.sqs.Worker }
output "worker" { value = module.subject.handlers.Worker }
output "existing_queue_url" { value = aws_sqs_queue.existing.url }
