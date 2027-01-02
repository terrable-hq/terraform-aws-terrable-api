#!/usr/bin/env bash
configure_resource_groups() {
  fixture_test=test_resource_groups
}

group_aws() { run_aws "$@" --endpoint-url http://floci:4566 --output json; }

assert_saved_group() {
  local group query tags
  group="$(group_aws resource-groups get-group --group "$group_name" --query Group)"
  query="$(group_aws resource-groups get-group-query --group "$group_name" --query GroupQuery.ResourceQuery)"
  tags="$(group_aws resource-groups get-tags --arn "$group_arn" --query Tags)"

  python3 -I - "$group_name" "$group_arn" "$group" "$query" "$tags" <<'PY'
import json, sys
name, arn = sys.argv[1:3]
group, query, tags = map(json.loads, sys.argv[3:])
assert group["Name"] == name == "terrable-floci-grouping", group
assert group["GroupArn"] == arn, group
assert group["Description"] == "Resources managed by the Floci-Grouping Terrable deployment.", group
assert tags == {"Environment": "test"}, tags
assert query["Type"] == "TAG_FILTERS_1_0", query
assert json.loads(query["Query"]) == {
    "ResourceTypeFilters": ["AWS::AllSupported"],
    "TagFilters": [{"Key": "terrable:deployment", "Values": ["Floci-Grouping"]}],
}, query
PY
}

assert_deployment_tags() {
  local deployment="$1"
  shift
  group_aws "$@" | python3 -I -c '
import json, sys
tags = json.load(sys.stdin)
if isinstance(tags, list):  # IAM returns key/value pairs.
    tags = {t["Key"]: t["Value"] for t in tags}
assert tags == {"Environment": "test", "terrable:deployment": sys.argv[1]}, (sys.argv[2], tags)
' "$deployment" "$*"
}

assert_membership() {
  assert_deployment_tags "$1" lambda list-tags --resource "$function_arn" --query Tags
  group_aws resource-groups list-group-resources --group "$group_name" |
    python3 -I -c '
import json, sys
group, log, function, deployment = sys.argv[1:]
result = json.load(sys.stdin)
assert not result.get("QueryErrors"), result
members = {r["Identifier"]["ResourceArn"] for r in result["Resources"]}
assert group not in members and log in members, result
assert (function in members) == (deployment == "Floci-Grouping"), result
' "$group_arn" "$log_group_arn" "$function_arn" "$1"
}

test_resource_groups() {
  local group_name group_arn function_arn log_group_arn
  assert_http_api Floci-Grouping
  group_name="$(run_terraform output -raw resource_group_name)"
  group_arn="$(run_terraform output -raw resource_group_arn)"
  function_arn="$(run_terraform output -raw function_arn)"
  log_group_arn="$(run_terraform output -raw log_group_arn)"

  assert_saved_group
  assert_deployment_tags Floci-Grouping apigatewayv2 get-api --api-id "$terrable_api_id" --query Tags
  assert_deployment_tags Floci-Grouping apigatewayv2 get-stage --api-id "$terrable_api_id" --stage-name '$default' --query Tags
  assert_deployment_tags Floci-Grouping iam list-role-tags --role-name Floci-Grouping-Echo --query Tags
  assert_deployment_tags Floci-Grouping logs list-tags-for-resource --resource-arn "$log_group_arn" --query tags
  assert_membership Floci-Grouping
  record_phase saved_group

  # Change just the deployment tag. The caller tag alone must not match.
  group_aws lambda tag-resource --resource "$function_arn" --tags '{"terrable:deployment":"other"}'
  assert_membership other
  run_terraform apply -auto-approve -input=false -no-color
  assert_membership Floci-Grouping
  record_phase membership_update
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
