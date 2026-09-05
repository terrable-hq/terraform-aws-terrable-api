#!/usr/bin/env bash
set -euo pipefail
terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
for terrable_name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_REGION; do
  if [[ -z "${!terrable_name:-}" ]]; then echo "$terrable_name is required for the opt-in real-AWS authorizer lifecycle." >&2; exit 2; fi
done
terrable_engine="${TERRABLE_CONTAINER_ENGINE:-docker}"
terrable_tf_image="docker.io/hashicorp/terraform:$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
terrable_node_image="docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5"
terrable_run_name="terrable-auth-$(date -u +%Y%m%d%H%M%S)-$$"
terrable_state_dir="$(mktemp -d "${TMPDIR:-/tmp}/terrable-aws-authorizers.XXXXXX")"
terrable_state_dir="$(cd "$terrable_state_dir" && pwd -P)"
chmod 700 "$terrable_state_dir"
terrable_may_have_state=false
terrable_update=false
terrable_credentials=(--env AWS_ACCESS_KEY_ID --env AWS_SECRET_ACCESS_KEY --env AWS_REGION --env AWS_DEFAULT_REGION="$AWS_REGION" --env AWS_EC2_METADATA_DISABLED=true)
if [[ -n "${AWS_SESSION_TOKEN:-}" ]]; then terrable_credentials+=(--env AWS_SESSION_TOKEN); fi
run_terraform() {
  "$terrable_engine" run --rm "${terrable_credentials[@]}" \
    --env CHECKPOINT_DISABLE=1 --env TF_DATA_DIR=/state/terraform-data \
    --env TF_VAR_region="$AWS_REGION" --env TF_VAR_api_name="$terrable_run_name" --env TF_VAR_public_delete="$terrable_update" \
    --volume "$terrable_root:/workspace:ro" --volume "$terrable_state_dir:/state" \
    --workdir /workspace/tests/integration/aws/authorizers "$terrable_tf_image" "$@"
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
      echo "AWS cleanup failed. Sensitive recovery state and cleanup log retained at $terrable_state_dir" >&2
      exit 1
    fi
  fi
  rm -r -- "$terrable_state_dir"
  exit "$exit_code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
run_terraform init -input=false -lockfile=readonly
terrable_may_have_state=true
run_terraform apply -auto-approve -input=false -no-color
run_terraform output -json > "$terrable_state_dir/outputs.json"
# Identity-only outputs select resources; their deployed configuration is inspected independently.
for terrable_version in v1 v2; do
  terrable_api_id="$(run_node -e 'const o=require("/state/outputs.json").verification.value; process.stdout.write(o.apis[process.argv[1]].id)' "$terrable_version")"
  if [[ "$terrable_version" == v1 ]]; then
    run_aws apigateway get-authorizers --rest-api-id "$terrable_api_id" --output json > "$terrable_state_dir/$terrable_version-authorizers.json"
  else
    run_aws apigatewayv2 get-authorizers --api-id "$terrable_api_id" --output json > "$terrable_state_dir/$terrable_version-authorizers.json"
  fi
done
run_node /workspace/tests/integration/aws/authorizers/inspect.mjs
run_node /workspace/tests/integration/aws/authorizers/verify.mjs
terrable_update=true
run_terraform apply -auto-approve -input=false -no-color
run_terraform output -json > "$terrable_state_dir/outputs.json"
run_node /workspace/tests/integration/aws/authorizers/verify.mjs
run_terraform plan -detailed-exitcode -input=false -no-color
run_terraform destroy -auto-approve -input=false -no-color
terrable_may_have_state=false
echo "PASS: real-AWS Cognito and Lambda authorization, updates, cache isolation, no drift and cleanup."
