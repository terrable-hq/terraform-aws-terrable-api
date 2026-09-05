#!/usr/bin/env bash
configure_iam() {
  terrable_floci_env_args=(--env FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true)
  fixture_test=test_iam
}

assert_role_policies() {
  local role_name="$1" expected_managed="$2" expected_inline="$3"
  local actual_managed actual_inline

  actual_managed="$(run_aws iam list-attached-role-policies \
    --role-name "$role_name" \
    --endpoint-url http://floci:4566 \
    --query 'sort(AttachedPolicies[].PolicyArn)' \
    --output text | tr '\t' ',')"
  actual_inline="$(run_aws iam list-role-policies \
    --role-name "$role_name" \
    --endpoint-url http://floci:4566 \
    --query 'sort(PolicyNames)' \
    --output text | tr '\t' ',')"

  if [[ "$actual_managed" != "$expected_managed" ]]; then
    echo "Unexpected managed policies for $role_name: $actual_managed" >&2
    return 1
  fi
  if [[ "$actual_inline" != "$expected_inline" ]]; then
    echo "Unexpected inline policies for $role_name: $actual_inline" >&2
    return 1
  fi
}

assert_function_environment() {
  local function_name="$1" expected_global="$2" expected_handler="$3" expected_override="$4"
  local actual

  actual="$(run_aws lambda get-function-configuration \
    --function-name "$function_name" \
    --endpoint-url http://floci:4566 \
    --query 'join(`,`, [Environment.Variables.GLOBAL_ONLY, Environment.Variables.HANDLER_ONLY, Environment.Variables.OVERRIDDEN])' \
    --output text)"

  if [[ "$actual" != "$expected_global,$expected_handler,$expected_override" ]]; then
    echo "Unexpected environment variables for $function_name: $actual" >&2
    return 1
  fi
}

test_iam() {
  assert_http_api terrable-floci-iam-test
  record_phase control_plane
  assert_role_policies \
    "$(run_terraform output -raw one_role_name)" \
    "$(run_terraform output -raw one_managed_policy_arns)" \
    "$(run_terraform output -raw one_inline_policy_names)"
  assert_role_policies \
    "$(run_terraform output -raw two_role_name)" \
    "$(run_terraform output -raw two_managed_policy_arns)" \
    "$(run_terraform output -raw two_inline_policy_names)"
  assert_role_policies \
    "$(run_terraform output -raw combined_role_name)" \
    "$(run_terraform output -raw combined_managed_policy_arns)" \
    "$(run_terraform output -raw combined_inline_policy_names)"
  assert_function_environment "$(run_terraform output -raw one_role_name)" initial one one
  assert_function_environment "$(run_terraform output -raw two_role_name)" initial two global
  assert_function_environment "$(run_terraform output -raw combined_role_name)" initial combined combined
  record_phase role_and_environment_configuration

  # The IAM collection calls each handler and verifies its complete allow/deny
  # matrix together with global, overridden and isolated environment values.
  run_bruno "IAM Policies" initial
  record_phase initial_handler_http

  terrable_environment_args=(--env TF_VAR_global_environment_value=updated)
  run_terraform apply -auto-approve -input=false -no-color
  record_phase environment_update
  assert_function_environment "$(run_terraform output -raw one_role_name)" updated one one
  assert_function_environment "$(run_terraform output -raw two_role_name)" updated two global
  assert_function_environment "$(run_terraform output -raw combined_role_name)" updated combined combined
  run_bruno "IAM Policies" updated
  record_phase updated_handler_http
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}

