#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
terrable_fixture="/workspace/tests/integration/aws/acm"

for terrable_name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_REGION TERRABLE_TEST_DOMAIN_NAME TERRABLE_TEST_HOSTED_ZONE_ID; do
  if [[ -z "${!terrable_name:-}" ]]; then
    echo "$terrable_name is required for the real-AWS ACM lifecycle." >&2
    exit 2
  fi
done

if [[ -n "${TERRABLE_CONTAINER_ENGINE:-}" ]]; then
  terrable_engine="$TERRABLE_CONTAINER_ENGINE"
elif command -v docker >/dev/null 2>&1; then
  terrable_engine="docker"
elif command -v podman >/dev/null 2>&1; then
  terrable_engine="podman"
else
  echo "The real-AWS ACM lifecycle requires Docker or Podman." >&2
  exit 1
fi

terrable_terraform_version="$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_terraform_image="docker.io/hashicorp/terraform:${terrable_terraform_version}"
terrable_aws_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
terrable_run_id="$(date -u +%Y%m%d%H%M%S)-$$"
terrable_api_name="terrable-acm-${terrable_run_id}"

if [[ "$(uname -s)" == "Darwin" ]]; then
  terrable_temp_base="/private/tmp"
else
  terrable_temp_base="/tmp"
fi

terrable_state_dir="$(mktemp -d "$terrable_temp_base/terrable-aws-acm.XXXXXX")"
terrable_state_volume="$terrable_state_dir:/state"
terrable_workspace_volume="$terrable_root:/workspace:ro"
terrable_may_have_state=false

terrable_credential_args=(
  --env AWS_ACCESS_KEY_ID
  --env AWS_SECRET_ACCESS_KEY
  --env AWS_REGION
  --env AWS_DEFAULT_REGION="$AWS_REGION"
  --env AWS_EC2_METADATA_DISABLED=true
)
if [[ -n "${AWS_SESSION_TOKEN:-}" ]]; then
  terrable_credential_args+=(--env AWS_SESSION_TOKEN)
fi

run_terraform() {
  "$terrable_engine" run --rm \
    "${terrable_credential_args[@]}" \
    --env CHECKPOINT_DISABLE=1 \
    --env TF_DATA_DIR=/state/terraform-data \
    --env TF_VAR_region="$AWS_REGION" \
    --env TF_VAR_api_name="$terrable_api_name" \
    --env TF_VAR_domain_name="$TERRABLE_TEST_DOMAIN_NAME" \
    --env TF_VAR_hosted_zone_id="$TERRABLE_TEST_HOSTED_ZONE_ID" \
    --volume "$terrable_workspace_volume" \
    --volume "$terrable_state_volume" \
    --workdir "$terrable_fixture" \
    "$terrable_terraform_image" \
      "$@"
}

run_aws() {
  "$terrable_engine" run --rm \
    "${terrable_credential_args[@]}" \
    "$terrable_aws_cli_image" \
      "$@"
}

cleanup() {
  local exit_code=$?

  if [[ "$terrable_may_have_state" == true ]]; then
    run_terraform destroy \
      -auto-approve \
      -input=false \
      -no-color \
      -state=/state/terraform.tfstate >/dev/null 2>&1 || true
  fi

  if [[ "$terrable_state_dir" == /tmp/terrable-aws-acm.* || "$terrable_state_dir" == /private/tmp/terrable-aws-acm.* ]]; then
    rm -r -- "$terrable_state_dir"
  fi

  exit "$exit_code"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

run_terraform init -backend=false -input=false -lockfile=readonly
terrable_may_have_state=true
run_terraform apply \
  -auto-approve \
  -input=false \
  -no-color \
  -state=/state/terraform.tfstate

terrable_managed_arn="$(run_terraform output -raw -state=/state/terraform.tfstate managed_certificate_arn)"
terrable_existing_arn="$(run_terraform output -raw -state=/state/terraform.tfstate existing_certificate_arn)"
terrable_output_domain="$(run_terraform output -raw -state=/state/terraform.tfstate managed_certificate_domain_name)"

if [[ "$terrable_existing_arn" != "$terrable_managed_arn" ]]; then
  echo "Existing-certificate mode did not return the managed certificate ARN." >&2
  exit 1
fi
if [[ "$terrable_output_domain" != "$TERRABLE_TEST_DOMAIN_NAME" ]]; then
  echo "Managed certificate domain output was '$terrable_output_domain'." >&2
  exit 1
fi

terrable_certificate_description="$(run_aws acm describe-certificate \
  --certificate-arn "$terrable_managed_arn" \
  --query 'Certificate.[DomainName,Status,Type]' \
  --output text)"
read -r terrable_actual_domain terrable_actual_status terrable_actual_type <<< "$terrable_certificate_description"
if [[ "$terrable_actual_domain" != "$TERRABLE_TEST_DOMAIN_NAME" || "$terrable_actual_status" != "ISSUED" || "$terrable_actual_type" != "AMAZON_ISSUED" ]]; then
  echo "Unexpected ACM certificate: $terrable_certificate_description" >&2
  exit 1
fi

terrable_validation_record="$(run_aws acm describe-certificate \
  --certificate-arn "$terrable_managed_arn" \
  --query 'Certificate.DomainValidationOptions[0].ResourceRecord.[Name,Type,Value]' \
  --output text)"
read -r terrable_record_name terrable_record_type terrable_record_value <<< "$terrable_validation_record"
terrable_route53_record="$(run_aws route53 list-resource-record-sets \
  --hosted-zone-id "$TERRABLE_TEST_HOSTED_ZONE_ID" \
  --start-record-name "$terrable_record_name" \
  --max-items 1 \
  --query 'ResourceRecordSets[0].[Name,Type,ResourceRecords[0].Value]' \
  --output text)"
if [[ "$terrable_route53_record" != "$terrable_validation_record" ]]; then
  echo "Route53 validation record '$terrable_route53_record' did not match ACM '$terrable_validation_record'." >&2
  exit 1
fi

set +e
run_terraform plan \
  -detailed-exitcode \
  -input=false \
  -no-color \
  -state=/state/terraform.tfstate \
  -out=/state/no-drift.tfplan
terrable_plan_exit=$?
set -e
if [[ "$terrable_plan_exit" != 0 ]]; then
  echo "Expected a no-drift plan; Terraform exited with $terrable_plan_exit." >&2
  exit 1
fi

echo "Real-AWS ACM lifecycle passed for $TERRABLE_TEST_DOMAIN_NAME."
