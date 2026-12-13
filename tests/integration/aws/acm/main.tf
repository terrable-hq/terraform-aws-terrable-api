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

provider "aws" {
  region = var.region
}

module "managed" {
  source = "../../../.."

  api_name                    = "${var.api_name}-managed"
  deployment_grouping_enabled = false
  tags = {
    Test = "terrable-acm"
  }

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

  acm_certificate = {
    existing_arn = module.managed.acm_certificate_arn
  }
}

output "managed_certificate_arn" {
  value = module.managed.acm_certificate_arn
}

output "managed_certificate_domain_name" {
  value = module.managed.acm_certificate_domain_name
}

output "existing_certificate_arn" {
  value = module.existing.acm_certificate_arn
}
