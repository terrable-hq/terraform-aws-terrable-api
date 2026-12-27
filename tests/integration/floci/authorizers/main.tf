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


variable "use_v1" { default = false }
variable "public_patch" { default = false }
module "subject" {
  source                       = "../../../.."
  api_name                     = "terrable-floci-authorizers"
  api_gateway_v1               = var.use_v1 ? {} : null
  deployment_grouping_enabled  = false
  build_directory              = "/state/build"
  global_environment_variables = { FIXTURE = "authorizers" }
  authorizers = {
    Customers = { cognito = merge(
      { user_pool_arn = "arn:aws:cognito-idp:us-east-1:000000000000:userpool/us-east-1_customers" },
      var.use_v1 ? {} : { client_ids = ["web"] }
    ) }
    Request = { lambda = { source = "${path.module}/Auth.ts" } }
    Staff = { lambda = {
      source                = "${path.module}/staff.py >> staff.authorize"
      runtime               = "python3.13"
      include               = ["staff_token.py"]
      environment_variables = { ALLOWED_TOKEN = "staff" }
    } }
    Policy = { lambda = merge(
      { source = "${path.module}/Auth.ts", environment_variables = { POLICY_RESPONSE = "true" } },
      var.use_v1 ? { type = "TOKEN" } : { payload_format_version = "1.0" }
    ) }
  }
  handlers = {
    Account = {
      source     = "${path.module}/Account.ts"
      authorizer = "Request"
      http = {
        GET    = "/"
        POST   = { path = "/", authorizer = "Staff" }
        DELETE = { path = "/", authorizer = "Policy" }
        PUT    = { path = "/", authorizer = "Customers" }
        HEAD   = { path = "/", authorizer = null }
        PATCH  = { path = "/", authorizer = var.public_patch ? null : "Request" }
      }
    }
  }
}
output "api_id" { value = module.subject.api_id }
output "api_endpoint" { value = module.subject.api_endpoint }
