terraform {
  required_version = ">= 1.15.0, < 2.0.0"

  required_providers {
    packager = {
      source  = "terrable-hq/packager"
      version = ">= 0.2.0, < 0.4.0"
    }

    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}
