#!/usr/bin/env bash
set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
for terrable_name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_REGION; do
  if [[ -z "${!terrable_name:-}" ]]; then
    echo "$terrable_name is required for the opt-in real-AWS HTTP routing lifecycle." >&2
    exit 2
  fi
done
if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine=docker
elif command -v podman >/dev/null 2>&1; then
  terrable_engine=podman
else
  echo "The real-AWS HTTP routing lifecycle requires Docker or Podman." >&2
  exit 1
fi
terrable_tf_image="docker.io/hashicorp/terraform:$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
terrable_node_image="docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5"
terrable_api_name="terrable-paths-$(date -u +%Y%m%d%H%M%S)-$$"
if [[ "$(uname -s)" == Darwin ]]; then
  terrable_temp_base=/private/tmp
else
  terrable_temp_base=/tmp
fi
terrable_state_dir="$(mktemp -d "$terrable_temp_base/terrable-aws-paths.XXXXXX")"
terrable_state_dir="$(cd "$terrable_state_dir" && pwd -P)"
chmod 700 "$terrable_state_dir"
terrable_may_have_state=false
terrable_credentials=(--env AWS_ACCESS_KEY_ID --env AWS_SECRET_ACCESS_KEY --env AWS_REGION --env AWS_DEFAULT_REGION="$AWS_REGION" --env AWS_EC2_METADATA_DISABLED=true)
if [[ -n "${AWS_SESSION_TOKEN:-}" ]]; then terrable_credentials+=(--env AWS_SESSION_TOKEN); fi
run_terraform() {
  "$terrable_engine" run --rm "${terrable_credentials[@]}" \
    --env CHECKPOINT_DISABLE=1 --env TF_DATA_DIR=/state/terraform-data \
    --env TF_VAR_region="$AWS_REGION" --env TF_VAR_api_name="$terrable_api_name" \
    --volume "$terrable_root:/workspace:ro" --volume "$terrable_state_dir:/state" \
    --workdir /workspace/tests/integration/aws/http_paths "$terrable_tf_image" "$@"
}
run_aws() { "$terrable_engine" run --rm "${terrable_credentials[@]}" "$terrable_cli_image" "$@"; }
run_node() {
  "$terrable_engine" run --rm --volume "$terrable_root:/workspace:ro" --volume "$terrable_state_dir:/state:ro" \
    "$terrable_node_image" "$@"
}
cleanup() {
  local exit_code=$?
  if [[ "$terrable_may_have_state" == true ]]; then
    if ! run_terraform destroy -auto-approve -input=false -no-color >"$terrable_state_dir/cleanup.log" 2>&1; then
      echo "AWS cleanup failed. Recovery state and cleanup log retained at $terrable_state_dir" >&2
      exit 1
    fi
  fi
  rm -r -- "$terrable_state_dir"
  exit "$exit_code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

terrable_account="$(run_aws sts get-caller-identity --query Account --output text)"
[[ "$terrable_account" =~ ^[0-9]{12}$ ]] || { echo "AWS did not return an account ID." >&2; exit 1; }
run_terraform init -input=false -lockfile=readonly
terrable_may_have_state=true
run_terraform apply -auto-approve -input=false -no-color
# Terraform outputs only select the resources to inspect and invoke.
terrable_api_id="$(run_terraform output -raw api_id)"
terrable_endpoint="$(run_terraform output -raw api_endpoint)"
run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" --output json > "$terrable_state_dir/routing-routes.json"
run_aws apigatewayv2 get-integrations --api-id "$terrable_api_id" --output json > "$terrable_state_dir/routing-integrations.json"
for terrable_handler in TestHandler Threads Thread Message Latest Files Any Explicit; do
  run_aws lambda get-policy --function-name "$terrable_api_name-$terrable_handler" \
    --query Policy --output text > "$terrable_state_dir/routing-policy-$terrable_handler.json"
done
run_node /workspace/tests/integration/floci/http_api/check-routing.mjs \
  /state "$terrable_api_id" "$terrable_api_name" "$AWS_REGION" "$terrable_account"

# Allow API deployment/permission propagation, then run each native assertion once.
run_node --input-type=module -e '
  const url = process.argv[1];
  for (let attempt = 0; attempt < 30; attempt++) {
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(10000) });
      if (response.status === 200 && await response.text() === "routing-root:GET:") process.exit(0);
    } catch {}
    await new Promise(resolve => setTimeout(resolve, 2000));
  }
  throw new Error("HTTP API root did not become ready");
' "${terrable_endpoint%/}/"
for terrable_folder in 'API Requests' 'HTTP Routing'; do
  TERRABLE_CONTAINER_ENGINE="$terrable_engine" TERRABLE_BRUNO_FOLDER="$terrable_folder" \
    TERRABLE_BRUNO_REPORT_DIR="$terrable_root/.terrable/test-results/aws-http-paths/$terrable_folder" \
    "$terrable_root/scripts/bruno.sh" "${terrable_endpoint%/}/" routing-root
done
run_terraform plan -detailed-exitcode -input=false -no-color
run_terraform destroy -auto-approve -input=false -no-color
terrable_may_have_state=false
terrable_remaining="$(run_aws apigatewayv2 get-apis --query "Items[?ApiId=='$terrable_api_id'].ApiId" --output text)"
[[ -z "$terrable_remaining" ]] || { echo "HTTP API survived destroy." >&2; exit 1; }
terrable_remaining="$(run_aws lambda list-functions --query "Functions[?starts_with(FunctionName, '$terrable_api_name-')].FunctionName" --output text)"
[[ -z "$terrable_remaining" ]] || { echo "HTTP routing Lambda functions survived destroy." >&2; exit 1; }
echo "PASS: real-AWS routing, parameter propagation, method precedence, root compatibility, permissions, no drift and cleanup."
