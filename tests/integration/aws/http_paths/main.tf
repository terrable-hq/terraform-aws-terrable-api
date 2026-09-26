terraform {
  required_version = ">= 1.15.0, < 2.0.0"
  backend "local" { path = "/state/terraform.tfstate" }
  required_providers { aws = { source = "hashicorp/aws", version = ">= 6.0" } }
}
variable "region" { type = string }
variable "api_name" { type = string }
provider "aws" { region = var.region }
module "subject" {
  source                      = "../../../.."
  api_name                    = var.api_name
  build_directory             = "/state/build"
  log_retention_days          = 1
  deployment_grouping_enabled = false
  # Keep the same routes and handler identities as the Floci fixture so both
  # targets exercise the shared native HTTP assertions and independent checker.
  handlers = {
    TestHandler = {
      source                = "${path.module}/Root.ts"
      environment_variables = { ROUTE_HANDLER = "root" }
      http                  = { GET = "/", POST = "/", PUT = "/" }
    }
    Threads = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "threads" }
      http                  = { GET = "/threads", POST = "/threads" }
    }
    Thread = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "thread" }
      http                  = { GET = "/threads/{id}" }
    }
    Message = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "message" }
      http                  = { GET = { path = "/threads/{id}/messages/{messageId}" } }
    }
    Latest = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "latest" }
      http                  = { GET = "/threads/latest" }
    }
    Files = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "files" }
      http                  = { GET = "/files/{proxy+}" }
    }
    Any = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "any" }
      http                  = { ANY = "/echo/{id}" }
    }
    Explicit = {
      source                = "${path.module}/../../floci/http_api/Routing.ts"
      environment_variables = { ROUTE_HANDLER = "explicit" }
      http                  = { get = "/echo/{id}" }
    }
  }
}

output "api_id" { value = module.subject.api_id }
output "api_endpoint" { value = module.subject.api_endpoint }
