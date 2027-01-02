#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [all|http-api|rust-http-api|go-http-api|python-http-api|ruby-http-api|java-http-api|dotnet-http-api|rest-api-regional|rest-api-edge|rest-api-cors|rest-api-paths|handler-timeouts|schedules|sqs|sqs-failures|{node,rust,go,python,ruby,java,dotnet}-sqs|resource-groups|iam-policies|authorizers-v1|authorizers-v2]" >&2
  exit 2
fi
terrable_scenario="${1:-all}"
case "$terrable_scenario" in
  all)
    # Local default retains all coverage. CI runs these in isolated matrix jobs.
    # Sequential local execution also permits one optional provider cache.
    bash "$0" http-api
    for language in rust go python ruby java dotnet; do
      bash "$0" "$language-http-api"
    done
    bash "$0" rest-api-regional
    bash "$0" rest-api-edge
    bash "$0" rest-api-cors
    bash "$0" rest-api-paths
    bash "$0" sqs
    bash "$0" sqs-failures
    for language in node rust go python ruby java dotnet; do
      bash "$0" "$language-sqs"
    done
    bash "$0" handler-timeouts
    bash "$0" schedules
    bash "$0" resource-groups
    bash "$0" iam-policies
    bash "$0" authorizers-v1
    exec bash "$0" authorizers-v2
    ;;
  rust-http-api|go-http-api|python-http-api|ruby-http-api|java-http-api|dotnet-http-api)
    terrable_fixture=http_api
    terrable_configure=configure_runtime_api
    ;;
  http-api) terrable_fixture=http_api; terrable_configure=configure_http_api ;;
  rest-api-regional) terrable_fixture=api_gateway; terrable_configure=configure_regional_api ;;
  rest-api-edge) terrable_fixture=api_gateway; terrable_configure=configure_edge_api ;;
  rest-api-cors) terrable_fixture=api_gateway; terrable_configure=configure_rest_cors ;;
  rest-api-paths) terrable_fixture=rest_paths; terrable_configure=configure_rest_paths ;;
  node-sqs|rust-sqs|go-sqs|python-sqs|ruby-sqs|java-sqs|dotnet-sqs)
    terrable_fixture=workers
    terrable_configure=configure_worker
    ;;
  sqs-failures) terrable_fixture=sqs_failures; terrable_configure=configure_sqs_failures ;;
  sqs) terrable_fixture=sqs; terrable_configure=configure_sqs ;;
  handler-timeouts) terrable_fixture=handler_timeouts; terrable_configure=configure_timeouts ;;
  schedules) terrable_fixture=schedules; terrable_configure=configure_schedules ;;
  resource-groups) terrable_fixture=resource_groups; terrable_configure=configure_resource_groups ;;
  iam-policies) terrable_fixture=iam_policies; terrable_configure=configure_iam ;;
  authorizers-v1) terrable_fixture=authorizers; terrable_configure=configure_rest_authorizers ;;
  authorizers-v2) terrable_fixture=authorizers; terrable_configure=configure_http_authorizers ;;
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
terrable_floci_image="${TERRABLE_FLOCI_IMAGE:-docker.io/floci/floci:2.8.0@sha256:092a38326ddcdee9f9c07bb1d192835951337ae7233e3c47c4e3939790a0bfea}"
terrable_aws_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"

# Acquire the inspection tool before creating infrastructure. Public ECR can
# throttle shared CI runners; AWS publishes the identical pinned image on Hub.
# Only image acquisition falls back: AWS commands and test assertions run once.
if ! "$terrable_engine" image inspect "$terrable_aws_cli_image" >/dev/null 2>&1; then
  if ! "$terrable_engine" pull "$terrable_aws_cli_image"; then
    echo "AWS CLI image unavailable from ECR; trying the official Docker Hub mirror at the same digest." >&2
    terrable_aws_cli_image="docker.io/amazon/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
    if ! "$terrable_engine" image inspect "$terrable_aws_cli_image" >/dev/null 2>&1; then
      "$terrable_engine" pull "$terrable_aws_cli_image" || {
        terrable_pull_status=$?
        echo "Unable to acquire the pinned AWS CLI image from either official registry; no test infrastructure was created." >&2
        exit "$terrable_pull_status"
      }
    fi
  fi
fi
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

terrable_fixture_args=()
terrable_environment_args=()
terrable_floci_env_args=()
fixture_prepare=:
# Select once. Each fixture keeps its test sequence beside its Terraform inputs.
source "$terrable_root/tests/integration/floci/$terrable_fixture/test.sh"
"$terrable_configure"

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
# Source staging can fail before the emulator cleanup handler is installed.
trap 'rm -r -- "$terrable_state_dir"' EXIT
terrable_state_volume="$terrable_state_dir:/state"
terrable_identity_args=()
terrable_floci_security_args=()
terrable_may_have_state=false

"$fixture_prepare"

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
  "$terrable_engine" run --rm \
    --network "$terrable_network" \
    ${terrable_identity_args[@]+"${terrable_identity_args[@]}"} \
    ${terrable_cache_args[@]+"${terrable_cache_args[@]}"} \
    ${terrable_fixture_args[@]+"${terrable_fixture_args[@]}"} \
    ${terrable_environment_args[@]+"${terrable_environment_args[@]}"} \
    --env CHECKPOINT_DISABLE=1 \
    --env TF_DATA_DIR=/state/terraform-data \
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

assert_api_description() {
  local description="$1" expected_name="$2" expected_type="$3"
  local observed_id observed_name observed_type
  read -r observed_id observed_name observed_type <<< "$description"
  if [[ "$observed_id" != "$terrable_api_id" || "$observed_name" != "$expected_name" || "$observed_type" != "$expected_type" ]]; then
    echo "Unexpected API: $description; expected $terrable_api_id $expected_name $expected_type." >&2
    return 1
  fi
}

assert_http_api() {
  local description
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_api_id/\$default/_user_request_/"
  description="$(run_aws apigatewayv2 get-api --api-id "$terrable_api_id" \
    --endpoint-url http://floci:4566 --query '[ApiId,Name,ProtocolType]' --output text)"
  assert_api_description "$description" "$1" HTTP
}

assert_rest_api() {
  local description
  terrable_invoke_endpoint="http://floci:4566/restapis/$terrable_api_id/default/_user_request_/"
  description="$(run_aws apigateway get-rest-api --rest-api-id "$terrable_api_id" \
    --endpoint-url http://floci:4566 --query '[id,name,endpointConfiguration.types[0]]' --output text)"
  assert_api_description "$description" "$1" "$2"
}

# Keep the state and emulator available if Terraform cannot destroy the fixture.
destroy_fixture() {
  run_terraform destroy -auto-approve -input=false -no-color || return 1
  terrable_may_have_state=false
}

cleanup() {
  local exit_code=$? child_name
  if [[ "$exit_code" != 0 ]]; then
    # Do not attribute a failed download/apply's elapsed time to cleanup.
    record_phase failed_phase
    "$terrable_engine" logs "$terrable_floci_container" >&2 || true
  fi
  if [[ "$terrable_may_have_state" == "true" ]]; then
    if ! destroy_fixture >"$terrable_report_dir/cleanup.log" 2>&1; then
      echo "Cleanup failed; state retained at $terrable_state_dir and cleanup output at $terrable_report_dir/cleanup.log" >&2
      exit 1
    fi
  fi

  "$terrable_engine" rm --force --volumes "$terrable_floci_container" >/dev/null 2>&1 || true
  # Scope fallback cleanup by both the emulator label and this run's namespace.
  local filters=(--filter label=floci_emulator=floci-aws --filter "label=floci_namespace=$terrable_network")
  while IFS= read -r child_name; do
    if [[ "$child_name" == "floci-aws-${terrable_network}-"* ]]; then
      "$terrable_engine" rm --force --volumes "$child_name" >/dev/null 2>&1 || true
    fi
  done < <("$terrable_engine" ps --all "${filters[@]}" --format '{{.Names}}')
  # Named Lambda code volumes survive docker rm --volumes.
  while IFS= read -r child_name; do
    if [[ "$child_name" == "floci-aws-${terrable_network}-code-"* ]]; then
      "$terrable_engine" volume rm "$child_name" >/dev/null 2>&1 || true
    fi
  done < <("$terrable_engine" volume ls --quiet "${filters[@]}")
  "$terrable_engine" network rm "$terrable_network" >/dev/null 2>&1 || true

  if [[ "$terrable_state_dir" == /tmp/terrable-floci.* || "$terrable_state_dir" == /private/tmp/terrable-floci.* ]]; then
    rm -r -- "$terrable_state_dir"
  fi
  record_phase cleanup
  printf 'total\t%d\nexit_code\t%d\n' "$((SECONDS - terrable_start_seconds))" "$exit_code" \
    | tee -a "$terrable_report_dir/timings.tsv"
  exit "$exit_code"
}

# A name collision can belong to a retained deployment. Until network creation
# succeeds, only the temporary directory belongs to this run.
"$terrable_engine" network create "$terrable_network" >/dev/null
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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
  --env FLOCI_DOCKER_HOST_OVERRIDE=floci \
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
# Keep readiness and provider installation independent of language toolchains.
terrable_terraform_image="${terrable_build_image:-$terrable_terraform_image}"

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
"$fixture_test"
destroy_fixture
record_phase destroy

echo "Verified $terrable_scenario and destroyed its deployment."
