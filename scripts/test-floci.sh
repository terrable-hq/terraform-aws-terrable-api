#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [all|http-api|rest-api]" >&2
  exit 2
fi
terrable_scenario="${1:-all}"
case "$terrable_scenario" in
  all)
    # Local default retains all coverage. CI runs these in isolated matrix jobs.
    # Sequential local execution also permits one optional provider cache.
    bash "$0" http-api
    exec bash "$0" rest-api
    ;;
  http-api) terrable_fixture=http_api ;;
  rest-api) terrable_fixture=api_gateway ;;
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
terrable_bruno_image="$(tr -d '[:space:]' < "$terrable_root/.bruno-image")"
terrable_aws_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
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
terrable_may_have_state=false

# Both versions exercise the same responses and imported-source update.
mkdir "$terrable_state_dir/src"
cp "$terrable_root/tests/integration/floci/api_gateway/src/"*.ts "$terrable_state_dir/src/"
if [[ "$terrable_scenario" == http-api ]]; then
  cp "$terrable_root/tests/integration/floci/http_api/Echo.ts" "$terrable_state_dir/src/Echo.ts"
fi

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
    --endpoint-url http://floci:4566 "$@"
}

run_bruno() {
  local expected_prefix="$1"
  TERRABLE_CONTAINER_ENGINE="$terrable_engine" \
  TERRABLE_BRUNO_NETWORK="$terrable_network" \
  TERRABLE_BRUNO_REPORT_DIR="${TERRABLE_BRUNO_REPORT_DIR:-$terrable_report_dir}/$expected_prefix" \
    bash "$terrable_root/scripts/bruno.sh" \
      "$terrable_invoke_endpoint" \
      "$expected_prefix"
}

check_plan() {
  # Preserve the actual refreshed plan for inspection. The test-only checker
  # names two exact Floci read-back exceptions; no state/plan mutation and no
  # production ignore_changes. HTTP and source-update checks remain mandatory.
  # Follow-up: https://github.com/terrable-hq/terraform-aws-terrable-api/issues/3
  local phase="$1" plan_exit=0
  local report_dir="$terrable_report_dir"
  run_terraform plan -detailed-exitcode -input=false -no-color \
    -out=/state/unchanged.tfplan || plan_exit=$?
  # Exit 2 means changes to inspect; every other nonzero result is an error.
  if [[ "$plan_exit" != 0 && "$plan_exit" != 2 ]]; then
    echo "Terraform plan failed ($plan_exit)." >&2
    return "$plan_exit"
  fi
  mkdir -p "$report_dir"
  run_terraform show -json /state/unchanged.tfplan > "$report_dir/$phase-plan.json"
  "$terrable_engine" run --rm --interactive --network none \
    --volume "$terrable_volume" --entrypoint node "$terrable_bruno_image" \
    /workspace/tests/integration/floci/check-plan.cjs < "$report_dir/$phase-plan.json"
}

cleanup() {
  local exit_code=$? child_name
  if [[ "$exit_code" != 0 ]]; then
    # Do not attribute a failed download/apply's elapsed time to cleanup.
    record_phase failed_phase
    "$terrable_engine" logs "$terrable_floci_container" >&2 || true
  fi
  if [[ "$terrable_may_have_state" == "true" ]]; then
    run_terraform destroy \
      -auto-approve \
      -input=false \
      -no-color >/dev/null 2>&1 || true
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

# These downloads are independent. Preparation must succeed before any resources
# are created; the helper checks every pull's status rather than losing failures.
TERRABLE_CONTAINER_ENGINE="$terrable_engine" sh "$terrable_root/scripts/prepare-test-images.sh" \
  "$terrable_floci_image" "$terrable_terraform_image" "$terrable_aws_cli_image" "$terrable_bruno_image"
record_phase image_preparation

"$terrable_engine" network create "$terrable_network" >/dev/null

# The guarded array expansions support empty arrays under macOS Bash 3.2 + nounset.
"$terrable_engine" run --detach \
  --user 0:0 \
  ${terrable_floci_security_args[@]+"${terrable_floci_security_args[@]}"} \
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

if [[ "$terrable_scenario" == http-api ]]; then
  terrable_api_id="$(run_terraform output -no-color -raw api_id)"
  terrable_api_endpoint="$(run_terraform output -no-color -raw api_endpoint)"

  terrable_api_description="$(
    "$terrable_engine" run --rm \
      --network "$terrable_network" \
      --env AWS_ACCESS_KEY_ID=test \
      --env AWS_SECRET_ACCESS_KEY=test \
      --env AWS_DEFAULT_REGION=us-east-1 \
      --env AWS_EC2_METADATA_DISABLED=true \
      --env AWS_PAGER= \
      "$terrable_aws_cli_image" \
      apigatewayv2 get-api \
      --api-id "$terrable_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[ApiId,Name,ProtocolType,ApiEndpoint]' \
      --output text
  )"

  read -r terrable_observed_id terrable_observed_name terrable_observed_protocol terrable_observed_endpoint <<< "$terrable_api_description"

  if [[ "$terrable_observed_id" != "$terrable_api_id" ]]; then
    echo "AWS CLI returned API ID '$terrable_observed_id'; expected '$terrable_api_id'." >&2
    exit 1
  fi

  if [[ "$terrable_observed_name" != "terrable-floci-test" ]]; then
    echo "AWS CLI returned API name '$terrable_observed_name'; expected 'terrable-floci-test'." >&2
    exit 1
  fi

  if [[ "$terrable_observed_protocol" != "HTTP" ]]; then
    echo "AWS CLI returned protocol '$terrable_observed_protocol'; expected 'HTTP'." >&2
    exit 1
  fi

  if [[ "$terrable_observed_endpoint" != "$terrable_api_endpoint" ]]; then
    echo "AWS CLI returned endpoint '$terrable_observed_endpoint'; expected '$terrable_api_endpoint'." >&2
    exit 1
  fi
  terrable_function_name="terrable-floci-test-TestHandler"
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_api_id/\$default/_user_request_/"

  terrable_integrations="$(run_aws apigatewayv2 get-integrations --api-id "$terrable_api_id" \
    --query '[length(Items),Items[0].IntegrationType,Items[0].IntegrationMethod,Items[0].PayloadFormatVersion,Items[0].IntegrationUri,Items[0].IntegrationId]' --output text)"
  read -r terrable_integration_count terrable_integration_type terrable_integration_method terrable_payload_version terrable_integration_uri terrable_integration_id <<< "$terrable_integrations"
  if [[ "$terrable_integration_count" != 1 || "$terrable_integration_type" != AWS_PROXY || "$terrable_integration_method" != POST || "$terrable_payload_version" != 1.0 || "$terrable_integration_uri" != "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:000000000000:function:$terrable_function_name/invocations" || -z "$terrable_integration_id" ]]; then
    echo "Unexpected V2 Lambda integration: $terrable_integrations" >&2
    exit 1
  fi
  for terrable_method in GET POST PUT; do
    terrable_route="$(run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" \
      --query "Items[?RouteKey=='$terrable_method /'].[RouteKey,AuthorizationType,Target]" --output text)"
    IFS=$'\t' read -r terrable_route_key terrable_authorization terrable_target <<< "$terrable_route"
    if [[ "$terrable_route_key" != "$terrable_method /" || "$terrable_authorization" != NONE || "$terrable_target" != "integrations/$terrable_integration_id" ]]; then
      echo "Unexpected V2 route for $terrable_method: $terrable_route" >&2
      exit 1
    fi
  done
  terrable_stage="$(run_aws apigatewayv2 get-stage --api-id "$terrable_api_id" \
    --stage-name '$default' --query '[StageName,AutoDeploy]' --output text)"
  read -r terrable_stage_name terrable_auto_deploy <<< "$terrable_stage"
  if [[ "$terrable_stage_name" != '$default' || "$terrable_auto_deploy" != True ]]; then
    echo "Unexpected V2 stage: $terrable_stage" >&2
    exit 1
  fi
else
  terrable_v1_api_id="$(run_terraform output -no-color -raw v1_api_id)"
  terrable_v1_api_description="$(
    "$terrable_engine" run --rm \
      --network "$terrable_network" \
      --env AWS_ACCESS_KEY_ID=test \
      --env AWS_SECRET_ACCESS_KEY=test \
      --env AWS_DEFAULT_REGION=us-east-1 \
      --env AWS_EC2_METADATA_DISABLED=true \
      --env AWS_PAGER= \
      "$terrable_aws_cli_image" \
      apigateway get-rest-api \
      --rest-api-id "$terrable_v1_api_id" \
      --endpoint-url http://floci:4566 \
      --query '[id,name]' \
      --output text
  )"

  read -r terrable_v1_observed_id terrable_v1_observed_name <<< "$terrable_v1_api_description"

  if [[ "$terrable_v1_observed_id" != "$terrable_v1_api_id" ]]; then
    echo "AWS CLI returned V1 REST API ID '$terrable_v1_observed_id'; expected '$terrable_v1_api_id'." >&2
    exit 1
  fi

  if [[ "$terrable_v1_observed_name" != "terrable-floci-v1-test" ]]; then
    echo "AWS CLI returned V1 REST API name '$terrable_v1_observed_name'; expected 'terrable-floci-v1-test'." >&2
    exit 1
  fi

  terrable_v1_root_resource_id="$(
    "$terrable_engine" run --rm \
      --network "$terrable_network" \
      --env AWS_ACCESS_KEY_ID=test \
      --env AWS_SECRET_ACCESS_KEY=test \
      --env AWS_DEFAULT_REGION=us-east-1 \
      --env AWS_EC2_METADATA_DISABLED=true \
      --env AWS_PAGER= \
      "$terrable_aws_cli_image" \
      apigateway get-resources \
      --rest-api-id "$terrable_v1_api_id" \
      --endpoint-url http://floci:4566 \
      --query 'items[?path==`/`].id | [0]' \
      --output text
  )"

  if [[ -z "$terrable_v1_root_resource_id" || "$terrable_v1_root_resource_id" == "None" ]]; then
    echo "AWS CLI did not return the V1 REST API root resource." >&2
    exit 1
  fi

  for terrable_v1_method in GET POST PUT; do
    terrable_v1_method_description="$(
      "$terrable_engine" run --rm \
        --network "$terrable_network" \
        --env AWS_ACCESS_KEY_ID=test \
        --env AWS_SECRET_ACCESS_KEY=test \
        --env AWS_DEFAULT_REGION=us-east-1 \
        --env AWS_EC2_METADATA_DISABLED=true \
        --env AWS_PAGER= \
        "$terrable_aws_cli_image" \
        apigateway get-method \
        --rest-api-id "$terrable_v1_api_id" \
        --resource-id "$terrable_v1_root_resource_id" \
        --http-method "$terrable_v1_method" \
        --endpoint-url http://floci:4566 \
        --query '[httpMethod,authorizationType]' \
        --output text
    )"

    read -r terrable_v1_observed_method terrable_v1_observed_authorization <<< "$terrable_v1_method_description"

    if [[ "$terrable_v1_observed_method" != "$terrable_v1_method" || "$terrable_v1_observed_authorization" != "NONE" ]]; then
      echo "AWS CLI returned V1 method '$terrable_v1_observed_method' with authorization '$terrable_v1_observed_authorization'; expected '$terrable_v1_method' with NONE." >&2
      exit 1
    fi
  done

  terrable_function_name="terrable-floci-v1-test-TestHandler"
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_v1_api_id/default/_user_request_/"
fi

terrable_lambda_config="$(run_aws lambda get-function-configuration \
  --function-name "$terrable_function_name" \
  --query '[Runtime,Handler,CodeSha256]' --output text)"
read -r terrable_runtime terrable_handler terrable_original_hash <<< "$terrable_lambda_config"
if [[ "$terrable_runtime" != "nodejs22.x" || "$terrable_handler" != "index.handler" || -z "$terrable_original_hash" ]]; then
  echo "Unexpected Lambda configuration: $terrable_lambda_config" >&2
  exit 1
fi

record_phase aws_inspection
run_bruno bundled
record_phase initial_http

check_plan bundled
record_phase initial_plan

# Changing an imported TypeScript file must update the uploaded ZIP and live response.
cp "$terrable_root/tests/integration/floci/api_gateway/updated-message.ts" "$terrable_state_dir/src/message.ts"
run_terraform apply -auto-approve -input=false -no-color
record_phase source_update
terrable_updated_hash="$(run_aws lambda get-function-configuration \
  --function-name "$terrable_function_name" --query CodeSha256 --output text)"
if [[ "$terrable_updated_hash" == "$terrable_original_hash" || -z "$terrable_updated_hash" ]]; then
  echo "Changing an imported TypeScript file did not update Lambda's code hash." >&2
  exit 1
fi
run_bruno updated
record_phase updated_verification
check_plan updated
record_phase updated_plan

run_terraform destroy \
  -auto-approve \
  -input=false \
  -no-color
record_phase destroy

terrable_may_have_state=false

echo "Verified $terrable_scenario through independent AWS/HTTP checks, refreshed plans, and destroy."
