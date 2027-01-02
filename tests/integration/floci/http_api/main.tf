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

variable "root_source" {
  type    = string
  default = "/state/src/Echo.ts >> index.echo"
}

variable "root_include" {
  type    = set(string)
  default = null
}

module "subject" {
  source = "../../../.."

  api_name           = "terrable-floci-test"
  runtime            = "nodejs22.x"
  log_retention_days = 7

  cors = {
    allow_origins     = ["https://app.example"]
    allow_methods     = ["GET", "POST", "PUT", "OPTIONS"]
    allow_headers     = ["content-type", "x-request-id"]
    expose_headers    = ["x-request-id"]
    allow_credentials = true
    max_age           = 7200
  }

  # The resource-groups scenario exercises deployment grouping separately.
  deployment_grouping_enabled = false

  build_directory = "/state/build"
  handlers = {
    TestHandler = {
      source  = var.root_source
      include = var.root_include
      timeout = 30
      # Floci retains an empty environment block after code updates. A real
      # value keeps the source-update and strict no-drift checks meaningful.
      environment_variables = { ROUTE_HANDLER = "root" }
      http = {
        GET  = "/"
        POST = "/"
        PUT  = "/"
      }
    }
    Threads = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "threads" }
      http = {
        GET  = "/threads"
        POST = "/threads"
      }
    }
    Thread = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "thread" }
      http                  = { GET = "/threads/{id}" }
    }
    Message = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "message" }
      http                  = { GET = { path = "/threads/{id}/messages/{messageId}" } }
    }
    Latest = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "latest" }
      http                  = { GET = "/threads/latest" }
    }
    Files = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "files" }
      http                  = { GET = "/files/{proxy+}" }
    }
    Any = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "any" }
      http                  = { ANY = "/echo/{id}" }
    }
    Explicit = {
      source                = "./Routing.ts"
      environment_variables = { ROUTE_HANDLER = "explicit" }
      http                  = { get = "/echo/{id}" }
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
