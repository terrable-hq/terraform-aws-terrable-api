terraform {
  required_version = ">= 1.15.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }

    packager = {
      source  = "terrable-hq/packager"
      version = ">= 0.2.0, < 0.4.0"
    }
  }
}

variable "region" {
  type = string
}

variable "api_name" {
  type = string
}

variable "domain_name" {
  type = string
}

variable "hosted_zone_id" {
  type = string
}

variable "api_version" {
  type    = string
  default = "v2"
}

provider "aws" {
  region = var.region
}

module "managed" {
  source = "../../../.."

  api_name                    = "${var.api_name}-managed"
  deployment_grouping_enabled = false
  tags = {
    Test = "terrable-custom-domain"
  }

  api_gateway_v1  = var.api_version == "v2" ? null : { endpoint_type = var.api_version == "v1-edge" ? "EDGE" : "REGIONAL" }
  custom_domain   = { managed = { domain_name = var.domain_name } }
  handlers        = { hello = { source = "handler.js", http = { GET = "/" } } }
  build_directory = "/state/build-managed"

  acm_certificate = {
    managed = {
      domain_name    = var.domain_name
      hosted_zone_id = var.hosted_zone_id
    }
  }
}

module "existing" {
  source = "../../../.."

  api_name                    = "${var.api_name}-existing"
  deployment_grouping_enabled = false

  api_gateway_v1  = var.api_version == "v2" ? null : { endpoint_type = var.api_version == "v1-edge" ? "EDGE" : "REGIONAL" }
  custom_domain   = { existing_name = module.managed.custom_domain.domain_name, base_path = "existing" }
  handlers        = { hello = { source = "handler.js", http = { GET = "/" } } }
  build_directory = "/state/build-existing"
}

output "managed_certificate_arn" {
  value = module.managed.acm_certificate_arn
}

output "managed_certificate_domain_name" {
  value = module.managed.acm_certificate_domain_name
}


output "managed_api_id" { value = module.managed.api_id }
output "existing_api_id" { value = module.existing.api_id }
output "custom_domain" { value = module.managed.custom_domain }

output "target_domain_name" { value = module.managed.custom_domain.target_domain_name }
output "domain_hosted_zone_id" { value = module.managed.custom_domain.hosted_zone_id }
