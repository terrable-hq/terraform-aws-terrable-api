mock_provider "aws" {
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-west-2:123456789012:certificate/managed"
      domain_validation_options = [{
        domain_name           = "api.example.com"
        resource_record_name  = "_validation.api.example.com"
        resource_record_type  = "CNAME"
        resource_record_value = "_validation.acm-validations.aws"
      }]
    }
  }

  mock_resource "aws_route53_record" {
    defaults = {
      fqdn = "_validation.api.example.com"
    }
  }
}

mock_provider "packager" {}

variables {
  api_name = "terrable-acm-test"
}

run "omits_certificate_resources_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_acm_certificate.this) == 0 &&
      length(aws_route53_record.certificate_validation) == 0 &&
      length(aws_acm_certificate_validation.this) == 0 &&
      output.acm_certificate_arn == null &&
      output.acm_certificate_domain_name == null
    )
    error_message = "Certificate management must remain opt-in."
  }
}

run "uses_an_existing_certificate_without_managing_it" {
  command = plan

  variables {
    acm_certificate = {
      existing_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/existing"
    }
  }

  assert {
    condition = (
      length(aws_acm_certificate.this) == 0 &&
      length(aws_route53_record.certificate_validation) == 0 &&
      length(aws_acm_certificate_validation.this) == 0 &&
      output.acm_certificate_arn == "arn:aws:acm:eu-west-2:123456789012:certificate/existing" &&
      output.acm_certificate_domain_name == null
    )
    error_message = "An existing ACM certificate must pass through without creating or validating certificate resources."
  }
}

run "requests_and_validates_a_managed_certificate" {
  command = apply

  variables {
    acm_certificate = {
      managed = {
        domain_name    = "api.example.com"
        hosted_zone_id = "Z0123456789ABC"
      }
    }
  }

  assert {
    condition = (
      aws_acm_certificate.this[0].domain_name == "api.example.com" &&
      aws_acm_certificate.this[0].validation_method == "DNS" &&
      aws_acm_certificate.this[0].tags["terrable:deployment"] == "terrable-acm-test" &&
      aws_route53_record.certificate_validation[0].zone_id == "Z0123456789ABC" &&
      aws_route53_record.certificate_validation[0].name == "_validation.api.example.com" &&
      aws_route53_record.certificate_validation[0].type == "CNAME" &&
      aws_route53_record.certificate_validation[0].records == toset(["_validation.acm-validations.aws"]) &&
      aws_acm_certificate_validation.this[0].certificate_arn == "arn:aws:acm:eu-west-2:123456789012:certificate/managed" &&
      aws_acm_certificate_validation.this[0].validation_record_fqdns == toset(["_validation.api.example.com"]) &&
      output.acm_certificate_arn == "arn:aws:acm:eu-west-2:123456789012:certificate/managed" &&
      output.acm_certificate_domain_name == "api.example.com"
    )
    error_message = "Managed certificates must be requested, tagged and DNS-validated in the caller-selected Route53 zone."
  }
}

run "rejects_mixed_managed_and_existing_modes" {
  command = plan

  variables {
    acm_certificate = {
      existing_arn = "arn:aws:acm:eu-west-2:123456789012:certificate/existing"
      managed = {
        domain_name    = "api.example.com"
        hosted_zone_id = "Z0123456789ABC"
      }
    }
  }

  expect_failures = [var.acm_certificate]
}

run "rejects_an_empty_certificate_configuration" {
  command = plan

  variables {
    acm_certificate = {}
  }

  expect_failures = [var.acm_certificate]
}

run "rejects_an_invalid_existing_certificate_arn" {
  command = plan

  variables {
    acm_certificate = {
      existing_arn = "not-an-acm-certificate-arn"
    }
  }

  expect_failures = [var.acm_certificate]
}

run "rejects_blank_managed_certificate_fields" {
  command = plan

  variables {
    acm_certificate = {
      managed = {
        domain_name    = " "
        hosted_zone_id = ""
      }
    }
  }

  expect_failures = [var.acm_certificate]
}
