# REST APIs require one resource per path segment. Terraform dependencies are
# between resource blocks, so each level references only the preceding level.
# Keep root methods/CORS at their existing addresses. Support up to 16 segments.
locals {
  api_gateway_v1_path_prefixes = toset(flatten([
    for path in distinct([for route in values(local.api_gateway_v1_routes) : route.path]) : [
      for depth in range(1, length(split("/", trimprefix(path, "/"))) + 1) :
      "/${join("/", slice(split("/", trimprefix(path, "/")), 0, depth))}"
    ] if path != "/"
  ]))

  # API Gateway allows only one variable child at each parent. Name-independent
  # keys let a parameter rename update that same resource in place, instead of
  # attempting to create a conflicting sibling alongside the old one.
  # Group before validation so invalid sibling names produce a variable error.
  api_gateway_v1_resource_groups = {
    for path in local.api_gateway_v1_path_prefixes : replace(path, "/[{][^}]+[}]/", "{}") => path...
  }
  api_gateway_v1_resource_specs = {
    for key, paths in local.api_gateway_v1_resource_groups : key => {
      depth      = length(split("/", trimprefix(paths[0], "/")))
      path_part  = reverse(split("/", paths[0]))[0]
      parent_key = replace("/${join("/", slice(split("/", trimprefix(paths[0], "/")), 0, length(split("/", trimprefix(paths[0], "/"))) - 1))}", "/[{][^}]+[}]/", "{}")
    }
  }
  api_gateway_v1_resource_ids = merge(
    var.api_gateway_v1 == null ? {} : { "/" = aws_api_gateway_rest_api.this[0].root_resource_id },
    { for key, resource in aws_api_gateway_resource.path_level_1 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_2 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_3 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_4 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_5 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_6 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_7 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_8 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_9 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_10 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_11 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_12 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_13 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_14 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_15 : key => resource.id },
    { for key, resource in aws_api_gateway_resource.path_level_16 : key => resource.id },
  )
  api_gateway_v1_cors_paths = var.api_gateway_v1 != null && local.cors != null ? toset([
    for route in values(local.api_gateway_v1_routes) : replace(route.path, "/[{][^}]+[}]/", "{}") if route.path != "/"
  ]) : toset([])
}

resource "aws_api_gateway_resource" "path_level_1" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 1 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_2" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 2 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_1[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_3" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 3 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_2[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_4" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 4 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_3[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_5" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 5 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_4[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_6" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 6 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_5[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_7" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 7 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_6[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_8" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 8 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_7[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_9" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 9 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_8[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_10" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 10 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_9[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_11" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 11 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_10[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_12" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 12 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_11[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_13" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 13 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_12[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_14" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 14 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_13[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_15" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 15 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_14[each.value.parent_key].id
  path_part   = each.value.path_part
}

resource "aws_api_gateway_resource" "path_level_16" {
  for_each = { for key, resource in local.api_gateway_v1_resource_specs : key => resource if resource.depth == 16 }

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_resource.path_level_15[each.value.parent_key].id
  path_part   = each.value.path_part
}
