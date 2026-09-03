locals {
  managed_acm_certificate = try(var.acm_certificate.managed, null)
  managed_acm_certificate_validation = local.managed_acm_certificate == null ? null : one(
    aws_acm_certificate.this[0].domain_validation_options
  )
}

resource "aws_acm_certificate" "this" {
  count = local.managed_acm_certificate == null ? 0 : 1

  domain_name       = local.managed_acm_certificate.domain_name
  validation_method = "DNS"
  tags              = local.deployment_tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "certificate_validation" {
  count = local.managed_acm_certificate == null ? 0 : 1

  zone_id = local.managed_acm_certificate.hosted_zone_id
  name    = local.managed_acm_certificate_validation.resource_record_name
  type    = local.managed_acm_certificate_validation.resource_record_type
  records = [local.managed_acm_certificate_validation.resource_record_value]
  ttl     = 60
}

resource "aws_acm_certificate_validation" "this" {
  count = local.managed_acm_certificate == null ? 0 : 1

  certificate_arn = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [
    aws_route53_record.certificate_validation[0].fqdn,
  ]
}
