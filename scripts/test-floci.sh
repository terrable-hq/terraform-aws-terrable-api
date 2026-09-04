#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [all|http-api|rest-api-regional|rest-api-edge|rest-api-cors|handler-timeouts|iam-policies|authorizers-v1|authorizers-v2]" >&2
  exit 2
fi
terrable_scenario="${1:-all}"
case "$terrable_scenario" in
  all)
    # Local default retains all coverage. CI runs these in isolated matrix jobs.
    # Sequential local execution also permits one optional provider cache.
    bash "$0" http-api
    bash "$0" rest-api-regional
    bash "$0" rest-api-edge
    bash "$0" rest-api-cors
    bash "$0" handler-timeouts
    bash "$0" iam-policies
    bash "$0" authorizers-v1
    exec bash "$0" authorizers-v2
    ;;
  http-api) terrable_fixture=http_api ;;
  rest-api-regional) terrable_fixture=api_gateway; terrable_endpoint_type=REGIONAL ;;
  rest-api-edge) terrable_fixture=api_gateway; terrable_endpoint_type=EDGE ;;
  rest-api-cors) terrable_fixture=api_gateway; terrable_endpoint_type=REGIONAL ;;
  handler-timeouts) terrable_fixture=handler_timeouts ;;
  iam-policies) terrable_fixture=iam_policies ;;
  authorizers-v1) terrable_fixture=authorizers; terrable_endpoint_type=REGIONAL ;;
  authorizers-v2) terrable_fixture=authorizers ;;
  *) echo "Unknown integration scenario: $terrable_scenario" >&2; exit 2 ;;
esac
echo "Running integration scenario: $terrable_scenario"

if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine="docker"
elif command -v podman >/dev/null 2>&1; then
  terrable_engine="podman"
else
  echo "The Floci integration test requires Docker or Podman." >&2
  exit 1
fi

terrable_engine_name="$(basename "$terrable_engine")"
terrable_terraform_version="$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_terraform_image="docker.io/hashicorp/terraform:${terrable_terraform_version}"
terrable_floci_image="${TERRABLE_FLOCI_IMAGE:-docker.io/floci/floci:1.7.0@sha256:bec9b9f749322444a57fb0f00d3e007ffd49015162361aab84ccecd9b4f5f8ed}"
terrable_aws_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
terrable_bruno_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_run_id="$$"
terrable_network="terrable-api-test-${terrable_scenario}-${terrable_run_id}"
terrable_floci_container="terrable-floci-${terrable_scenario}-${terrable_run_id}"
terrable_volume="$terrable_root:/workspace:ro"
terrable_start_seconds=$SECONDS
terrable_phase_seconds=$SECONDS
terrable_report_dir="$terrable_root/.terrable/test-results/floci/$terrable_scenario"
mkdir -p "$terrable_report_dir"
printf 'phase\tseconds\n' > "$terrable_report_dir/timings.tsv"

record_phase() {
  printf '%s\t%d\n' "$1" "$((SECONDS - terrable_phase_seconds))" \
    | tee -a "$terrable_report_dir/timings.tsv"
  terrable_phase_seconds=$SECONDS
}

# Cache only provider packages, never state, plans, source or build artifacts.
# Terraform still verifies cached packages against the read-only lock file.
# Opt-in locally: concurrent runs must not write to the same provider cache.
terrable_cache_args=()
if [[ -n "${TERRABLE_PROVIDER_CACHE_DIR:-}" ]]; then
  mkdir -p "$TERRABLE_PROVIDER_CACHE_DIR"
  terrable_cache_dir="$(cd "$TERRABLE_PROVIDER_CACHE_DIR" && pwd -P)"
  terrable_cache_volume="$terrable_cache_dir:/provider-cache"
  if [[ -e /sys/fs/selinux/enforce ]]; then
    terrable_cache_volume="$terrable_cache_volume,Z"
  fi
  terrable_cache_args+=(--env TF_PLUGIN_CACHE_DIR=/provider-cache --volume "$terrable_cache_volume")
fi

terrable_endpoint_args=()
terrable_environment_args=()
if [[ "$terrable_fixture" == api_gateway ]]; then
  terrable_endpoint_args+=(--env TF_VAR_endpoint_type="$terrable_endpoint_type")
fi
if [[ "$terrable_scenario" == rest-api-cors ]]; then
  terrable_endpoint_args+=(--env TF_VAR_cors_enabled=true)
fi

if [[ "$terrable_scenario" == authorizers-v1 ]]; then
  terrable_endpoint_args+=(--env TF_VAR_use_v1=true)
fi

# Floci launches the real Lambda runtime through the local engine's Docker API.
# For remote Podman this path belongs to the VM, not the macOS host.
if [[ -n "${TERRABLE_DOCKER_SOCKET:-}" ]]; then
  terrable_docker_socket="$TERRABLE_DOCKER_SOCKET"
elif [[ "$terrable_engine_name" == "podman" ]]; then
  terrable_docker_socket="$("$terrable_engine" info --format '{{.Host.RemoteSocket.Path}}')"
  terrable_docker_socket="${terrable_docker_socket#unix://}"
else
  terrable_docker_socket="/var/run/docker.sock"
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
  terrable_temp_base="/private/tmp"
else
  terrable_temp_base="/tmp"
fi

terrable_state_dir="$(mktemp -d "$terrable_temp_base/terrable-floci.XXXXXX")"
terrable_state_volume="$terrable_state_dir:/state"
terrable_identity_args=()
terrable_floci_security_args=()
terrable_floci_env_args=()
terrable_may_have_state=false

if [[ "$terrable_scenario" == iam-policies ]]; then
  terrable_floci_env_args+=(--env FLOCI_SERVICES_IAM_ENFORCEMENT_ENABLED=true)
fi

# Copy only the sources owned by each scenario into its disposable state volume.
case "$terrable_scenario" in
  http-api|rest-api-regional|rest-api-edge|rest-api-cors)
    mkdir "$terrable_state_dir/src"
    cp "$terrable_root/tests/integration/floci/api_gateway/src/"*.ts "$terrable_state_dir/src/"
    if [[ "$terrable_scenario" == http-api ]]; then
      cp "$terrable_root/tests/integration/floci/http_api/Echo.ts" "$terrable_state_dir/src/Echo.ts"
    elif [[ "$terrable_scenario" == rest-api-cors ]]; then
      cp "$terrable_root/tests/integration/floci/api_gateway/src/CorsEcho.ts" "$terrable_state_dir/src/Echo.ts"
    fi
    ;;
  handler-timeouts)
    mkdir "$terrable_state_dir/src"
    cp "$terrable_root/tests/integration/floci/handler_timeouts/Slow.ts" "$terrable_state_dir/src/"
    ;;
esac

if [[ -e /sys/fs/selinux/enforce ]]; then
  terrable_volume="$terrable_root:/workspace:ro,Z"
  terrable_state_volume="$terrable_state_dir:/state:Z"
fi

if [[ "$terrable_engine_name" == "podman" ]]; then
  terrable_identity_args+=(--userns=keep-id)
elif [[ "$terrable_engine_name" == "docker" && "$(uname -s)" == "Linux" ]]; then
  terrable_identity_args+=(--user "$(id -u):$(id -g)")
fi

if [[ "$terrable_engine_name" == "podman" || -e /sys/fs/selinux/enforce ]]; then
  # A mounted engine socket also needs permission to connect to the host service.
  # Limit the SELinux exemption to this trusted, socket-owning emulator container.
  terrable_floci_security_args+=(--security-opt label=disable)
fi

run_terraform() {
  # Floci mutates a shared REST resource method map without synchronization;
  # parallel PutMethod calls can lose methods. Serialize only this emulator fixture.
  "$terrable_engine" run --rm \
    --network "$terrable_network" \
    ${terrable_identity_args[@]+"${terrable_identity_args[@]}"} \
    ${terrable_cache_args[@]+"${terrable_cache_args[@]}"} \
    ${terrable_endpoint_args[@]+"${terrable_endpoint_args[@]}"} \
    ${terrable_environment_args[@]+"${terrable_environment_args[@]}"} \
    --env CHECKPOINT_DISABLE=1 \
    --env TF_DATA_DIR=/state/terraform-data \
    --env TF_CLI_ARGS_apply=-parallelism=1 \
    --env TF_CLI_ARGS_destroy=-parallelism=1 \
    --volume "$terrable_volume" \
    --volume "$terrable_state_volume" \
    --workdir "/workspace/tests/integration/floci/$terrable_fixture" \
    "$terrable_terraform_image" \
      "$@"
}

run_aws() {
  "$terrable_engine" run --rm \
    --network "$terrable_network" \
    --env AWS_ACCESS_KEY_ID=test \
    --env AWS_SECRET_ACCESS_KEY=test \
    --env AWS_DEFAULT_REGION=us-east-1 \
    --env AWS_EC2_METADATA_DISABLED=true \
    --env AWS_PAGER= \
    "$terrable_aws_cli_image" \
    "$@"
}

run_bruno() {
  local folder="$1" expected_prefix="${2:-}" report_name
  report_name="${3:-${expected_prefix:-iam}}"
  local bruno_args=("$terrable_invoke_endpoint")
  if [[ -n "$expected_prefix" ]]; then
    bruno_args+=("$expected_prefix")
  fi
  TERRABLE_CONTAINER_ENGINE="$terrable_engine" \
  TERRABLE_BRUNO_NETWORK="$terrable_network" \
  TERRABLE_BRUNO_FOLDER="$folder" \
  TERRABLE_BRUNO_REPORT_DIR="${TERRABLE_BRUNO_REPORT_DIR:-$terrable_report_dir}/$report_name" \
    bash "$terrable_root/scripts/bruno.sh" \
      "${bruno_args[@]}"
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

assert_function_timeout() {
  local function_name="$1" expected_timeout="$2" actual_timeout

  actual_timeout="$(run_aws lambda get-function-configuration \
    --function-name "$function_name" \
    --endpoint-url http://floci:4566 \
    --query Timeout \
    --output text)"

  if [[ "$actual_timeout" != "$expected_timeout" ]]; then
    echo "Unexpected timeout for $function_name: $actual_timeout; expected $expected_timeout." >&2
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

# Stock Floci 1.7.0 has no REST DeleteAuthorizer endpoint. As with the existing
# preflight fixture workaround, relinquish only these disposable child records;
# Terraform destroys their API/functions and removing the isolated emulator
# discards its remaining authorizer records. Native deletion is tested on AWS.
prepare_authorizer_rest_teardown() {
  if [[ "$terrable_scenario" == authorizers-v1 ]]; then
    local resource
    while IFS= read -r resource; do
      case "$resource" in
        module.subject.aws_api_gateway_authorizer.*)
          run_terraform state rm -backup=/state/authorizer-teardown.backup "$resource" || return 1 ;;
      esac
    done < <(run_terraform state list)
  fi
}

cleanup() {
  local exit_code=$? child_name
  if [[ "$exit_code" != 0 ]]; then
    # Do not attribute a failed download/apply's elapsed time to cleanup.
    record_phase failed_phase
    "$terrable_engine" logs "$terrable_floci_container" >&2 || true
  fi
  if [[ "$terrable_may_have_state" == "true" ]]; then
    prepare_authorizer_rest_teardown || true
    run_terraform destroy \
      -auto-approve \
      -input=false \
      -no-color >"$terrable_report_dir/cleanup.log" 2>&1 || {
        if [[ "$terrable_fixture" == authorizers ]]; then
          echo "Cleanup failed; state retained at $terrable_state_dir and cleanup output at $terrable_report_dir/cleanup.log" >&2
          exit 1
        fi
      }
  fi

  "$terrable_engine" rm --force --volumes "$terrable_floci_container" >/dev/null 2>&1 || true
  # Reap only this run's Lambda containers, including any left by a failed apply.
  while IFS= read -r child_name; do
    if [[ "$child_name" == "floci-${terrable_network}-"* ]]; then
      "$terrable_engine" rm --force --volumes "$child_name" >/dev/null 2>&1 || true
    fi
  done < <("$terrable_engine" ps --all --format '{{.Names}}')
  "$terrable_engine" network rm "$terrable_network" >/dev/null 2>&1 || true

  if [[ "$terrable_state_dir" == /tmp/terrable-floci.* || "$terrable_state_dir" == /private/tmp/terrable-floci.* ]]; then
    rm -r -- "$terrable_state_dir"
  fi
  record_phase cleanup
  printf 'total\t%d\nexit_code\t%d\n' "$((SECONDS - terrable_start_seconds))" "$exit_code" \
    | tee -a "$terrable_report_dir/timings.tsv"
  exit "$exit_code"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"$terrable_engine" network create "$terrable_network" >/dev/null

# The guarded array expansions support empty arrays under macOS Bash 3.2 + nounset.
"$terrable_engine" run --detach \
  --user 0:0 \
  ${terrable_floci_security_args[@]+"${terrable_floci_security_args[@]}"} \
  ${terrable_floci_env_args[@]+"${terrable_floci_env_args[@]}"} \
  --name "$terrable_floci_container" \
  --network "$terrable_network" \
  --network-alias floci \
  --env FLOCI_HOSTNAME=floci \
  --env FLOCI_DOCKER_RESOURCE_NAMESPACE="$terrable_network" \
  --env FLOCI_SERVICES_LAMBDA_DOCKER_NETWORK="$terrable_network" \
  --env FLOCI_SERVICES_LAMBDA_DOCKER_HOST_OVERRIDE=floci \
  --volume "$terrable_docker_socket:/var/run/docker.sock" \
  "$terrable_floci_image" >/dev/null

if ! "$terrable_engine" run --rm \
  --network "$terrable_network" \
  --entrypoint /bin/sh \
  "$terrable_terraform_image" \
  -c 'for attempt in $(seq 1 30); do response=$(wget -q -O - http://floci:4566/_floci/init 2>/dev/null || true); echo "$response" | grep -q '"'"'"ready"'"'":true' && exit 0; sleep 1; done; exit 1'; then
  echo "Floci did not become ready." >&2
  "$terrable_engine" logs "$terrable_floci_container" >&2
  exit 1
fi

record_phase emulator_start
run_terraform init -input=false -lockfile=readonly
record_phase provider_init

terrable_may_have_state=true

if ! run_terraform apply \
  -auto-approve \
  -input=false \
  -no-color; then
  "$terrable_engine" logs "$terrable_floci_container" >&2
  exit 1
fi
record_phase initial_apply

terrable_api_id="$(run_terraform output -no-color -raw api_id)"
if [[ "$terrable_scenario" == http-api || "$terrable_scenario" == handler-timeouts || "$terrable_scenario" == iam-policies || "$terrable_scenario" == authorizers-v2 ]]; then
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_api_id/\$default/_user_request_/"
  terrable_api_description="$(
    run_aws \
      apigatewayv2 get-api \
      --api-id "$terrable_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[ApiId,Name,ProtocolType]' \
      --output text
  )"
  read -r terrable_observed_id terrable_observed_name terrable_observed_type <<< "$terrable_api_description"
  if [[ "$terrable_fixture" == authorizers ]]; then
    terrable_expected_name="terrable-floci-authorizers"
  elif [[ "$terrable_scenario" == handler-timeouts ]]; then
    terrable_expected_name="terrable-floci-timeout-test"
  elif [[ "$terrable_scenario" == iam-policies ]]; then
    terrable_expected_name="terrable-floci-iam-test"
  else
    terrable_expected_name="terrable-floci-test"
  fi
  terrable_expected_type="HTTP"
else
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_api_id/default/_user_request_/"
  terrable_api_description="$(
    run_aws \
      apigateway get-rest-api \
      --rest-api-id "$terrable_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[id,name,endpointConfiguration.types[0]]' \
      --output text
  )"
  read -r terrable_observed_id terrable_observed_name terrable_observed_type <<< "$terrable_api_description"
  terrable_expected_name="terrable-floci-v1-test"
  if [[ "$terrable_fixture" == authorizers ]]; then terrable_expected_name="terrable-floci-authorizers"; fi
  terrable_expected_type="$terrable_endpoint_type"
fi

if [[ "$terrable_observed_id" != "$terrable_api_id" ]]; then
  echo "AWS CLI returned API ID '$terrable_observed_id'; expected '$terrable_api_id'." >&2
  exit 1
fi
if [[ "$terrable_observed_name" != "$terrable_expected_name" ]]; then
  echo "AWS CLI returned API name '$terrable_observed_name'; expected '$terrable_expected_name'." >&2
  exit 1
fi
if [[ "$terrable_observed_type" != "$terrable_expected_type" ]]; then
  echo "AWS CLI returned API type '$terrable_observed_type'; expected '$terrable_expected_type'." >&2
  exit 1
fi

if [[ "$terrable_scenario" == http-api ]]; then
  terrable_cors_description="$(
    run_aws \
      apigatewayv2 get-api \
      --api-id "$terrable_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[join(`,`,CorsConfiguration.AllowOrigins),join(`,`,sort(CorsConfiguration.AllowMethods)),join(`,`,sort(CorsConfiguration.AllowHeaders)),join(`,`,CorsConfiguration.ExposeHeaders),CorsConfiguration.MaxAge,CorsConfiguration.AllowCredentials]' \
      --output text
  )"
  read -r terrable_cors_origins terrable_cors_methods terrable_cors_headers terrable_cors_exposed terrable_cors_max_age terrable_cors_credentials <<< "$terrable_cors_description"
  if [[ "$terrable_cors_origins" != "https://app.example" ||
    "$terrable_cors_methods" != "GET,OPTIONS,POST,PUT" ||
    "$terrable_cors_headers" != "content-type,x-request-id" ||
    "$terrable_cors_exposed" != "x-request-id" ||
    "$terrable_cors_max_age" != "7200" ||
    "$terrable_cors_credentials" != "True" ]]; then
    echo "Unexpected V2 CORS configuration: $terrable_cors_description" >&2
    exit 1
  fi
fi
record_phase control_plane

if [[ "$terrable_fixture" == authorizers ]]; then
  source "$terrable_root/scripts/verify-authorizers-floci.sh"
  verify_authorizers
  terrable_missing_status=401
  # With caching disabled, REST REQUEST authorizers evaluate absent headers and
  # this fixture returns a Deny policy (403); HTTP APIs prevalidate identity (401).
  if [[ "$terrable_scenario" == authorizers-v1 ]]; then terrable_missing_status=403; fi
  run_bruno "Authorizers" "$terrable_missing_status" initial
  run_bruno "Authorizers Missing" "$terrable_missing_status" missing
  if [[ "$terrable_scenario" == authorizers-v2 ]]; then run_bruno "Authorizers JWT" "" jwt; fi
  record_phase authorization_http
  terrable_environment_args=(--env TF_VAR_public_patch=true)
  run_terraform apply -auto-approve -input=false -no-color
  run_bruno "Authorizers" 200 updated
  if [[ "$terrable_scenario" == authorizers-v1 ]]; then
    run_terraform plan -input=false -no-color -out=/state/authorization.tfplan
    run_terraform show -json /state/authorization.tfplan > "$terrable_state_dir/authorization-plan.json"
    "$terrable_engine" run --rm --volume "$terrable_root:/workspace:ro" --volume "$terrable_state_dir:/state:ro" \
      docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
      /workspace/scripts/check-authorizer-floci-plan.mjs /state/authorization-plan.json
  else
    run_terraform plan -detailed-exitcode -input=false -no-color
  fi
  record_phase authorization_update_and_drift_check
elif [[ "$terrable_scenario" == handler-timeouts ]]; then
  assert_function_timeout "$(run_terraform output -raw override_function_name)" 2
  assert_function_timeout "$(run_terraform output -raw global_function_name)" 3
  record_phase function_timeouts

  # The timeout collection proves both slow handlers fail at the HTTP boundary.
  run_bruno "Handler Timeouts" "" timeout
  record_phase timeout_http

elif [[ "$terrable_scenario" == iam-policies ]]; then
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

else
  # Verify the API from a consumer's point of view. The stored collection calls
  # GET, POST and PUT and checks their status and complete response bodies.
  run_bruno "API Gateway V1" bundled
  if [[ "$terrable_scenario" == rest-api-cors ]]; then
    run_bruno "CORS V1" bundled
  fi
  record_phase initial_http

  if [[ "$terrable_scenario" != rest-api-cors ]]; then
    # A changed imported source file must change the behaviour after the next apply.
    cp "$terrable_root/tests/integration/floci/api_gateway/updated-message.ts" "$terrable_state_dir/src/message.ts"
    run_terraform apply -auto-approve -input=false -no-color
    record_phase source_update
    run_bruno "API Gateway V1" updated
    record_phase updated_http
  fi
fi

if [[ "$terrable_scenario" == rest-api-cors ]]; then
  # Floci 1.7.0 cannot delete preflight response resources directly. This state
  # is disposable; let deletion of the parent REST API remove those children.
  run_terraform state rm \
    -backup=/state/terraform.tfstate.backup \
    'module.subject_v1.aws_api_gateway_integration_response.cors_preflight[0]' \
    'module.subject_v1.aws_api_gateway_method_response.cors_preflight[0]'
fi

prepare_authorizer_rest_teardown
run_terraform destroy \
  -auto-approve \
  -input=false \
  -no-color
record_phase destroy

terrable_may_have_state=false

if [[ "$terrable_fixture" == authorizers ]]; then
  echo "Verified $terrable_scenario through independent authorization inspection, allow/deny/public HTTP behaviour, authorization updates, a checked plan (V1 permits only its known timeout read-back gap), and destroy."
elif [[ "$terrable_scenario" == handler-timeouts ]]; then
  echo "Verified $terrable_scenario through independent Lambda configuration, Bruno timeout behaviour, and destroy."
elif [[ "$terrable_scenario" == iam-policies ]]; then
  echo "Verified $terrable_scenario through independent role/environment inspection, Bruno behaviour before and after an environment update, no drift, and destroy."
elif [[ "$terrable_scenario" == rest-api-cors ]]; then
  echo "Verified $terrable_scenario through HTTP preflight and actual-response behaviour, then destroy."
else
  echo "Verified $terrable_scenario through HTTP behaviour before and after a source update, then destroy."
fi
