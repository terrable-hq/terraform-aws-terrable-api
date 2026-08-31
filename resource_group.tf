# AWS Resource Groups provides the deployment-wide discovery view. Terraform
# state remains authoritative for lifecycle, including resources AWS cannot tag.
resource "aws_resourcegroups_group" "this" {
  count = var.deployment_grouping_enabled ? 1 : 0

  name        = "terrable-${substr(replace(lower(var.api_name), "/[^a-z0-9_.-]/", "-"), 0, 119)}"
  description = "Resources managed by the ${var.api_name} Terrable deployment."

  resource_query {
    type = "TAG_FILTERS_1_0"
    query = jsonencode({
      ResourceTypeFilters = ["AWS::AllSupported"]
      TagFilters = [{
        Key    = local.deployment_tag_key
        Values = [var.api_name]
      }]
    })
  }

  # Group tags describe the container and do not determine its membership.
  tags = var.tags
}
