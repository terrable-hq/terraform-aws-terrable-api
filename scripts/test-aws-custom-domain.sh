#!/usr/bin/env bash

set -euo pipefail

terrable_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
terrable_fixture="/workspace/tests/integration/aws/custom_domain"

for terrable_name in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_REGION TERRABLE_TEST_DOMAIN_NAME TERRABLE_TEST_HOSTED_ZONE_ID; do
  if [[ -z "${!terrable_name:-}" ]]; then
    echo "$terrable_name is required for the real-AWS custom-domain lifecycle." >&2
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
  echo "The real-AWS custom-domain lifecycle requires Docker or Podman." >&2
  exit 1
fi

terrable_terraform_version="$(tr -d '[:space:]' < "$terrable_root/.terraform-version")"
terrable_terraform_image="docker.io/hashicorp/terraform:${terrable_terraform_version}"
terrable_aws_cli_image="public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"
terrable_run_id="$(date -u +%Y%m%d%H%M%S)-$$"
terrable_api_name="terrable-domain-${terrable_run_id}"

if [[ "$(uname -s)" == "Darwin" ]]; then
  terrable_temp_base="/private/tmp"
else
  terrable_temp_base="/tmp"
fi

terrable_api_version="${TERRABLE_TEST_API_VERSION:-v2}"
case "$terrable_api_version" in
  v1|v2) ;;
  v1-edge) [[ "$AWS_REGION" == us-east-1 ]] || { echo "v1-edge managed certificate tests require AWS_REGION=us-east-1." >&2; exit 2; } ;;
  *) echo "TERRABLE_TEST_API_VERSION must be v1, v2, or v1-edge." >&2; exit 2 ;;
esac


terrable_state_dir="$(mktemp -d "$terrable_temp_base/terrable-aws-domain.XXXXXX")"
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
    --env TF_VAR_api_version="$terrable_api_version" \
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
      -state=/state/terraform.tfstate || {
        echo "Cleanup failed; Terraform state retained at $terrable_state_dir." >&2
        exit 1
      }
  fi

  if [[ "$terrable_state_dir" == /tmp/terrable-aws-domain.* || "$terrable_state_dir" == /private/tmp/terrable-aws-domain.* ]]; then
    rm -r -- "$terrable_state_dir"
  fi

  exit "$exit_code"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

run_terraform init -backend=false -input=false -lockfile=readonly
terrable_may_have_state=true
run_terraform apply -auto-approve -input=false -no-color -state=/state/terraform.tfstate
terrable_managed_id="$(run_terraform output -raw -state=/state/terraform.tfstate managed_api_id)"
terrable_existing_id="$(run_terraform output -raw -state=/state/terraform.tfstate existing_api_id)"
terrable_certificate="$(run_terraform output -raw -state=/state/terraform.tfstate managed_certificate_arn)"
terrable_status="$(run_aws acm describe-certificate --certificate-arn "$terrable_certificate" --query Certificate.Status --output text)"
[[ "$terrable_status" == ISSUED ]] || { echo "Certificate was not issued." >&2; exit 1; }

if [[ "$terrable_api_version" == v2 ]]; then
  terrable_details="$(run_aws apigatewayv2 get-domain-name --domain-name "$TERRABLE_TEST_DOMAIN_NAME" --query 'DomainNameConfigurations[0].[ApiGatewayDomainName,HostedZoneId,CertificateArn,EndpointType,SecurityPolicy]' --output text)"
  terrable_expected_type=REGIONAL
  terrable_stage='$default'
  for terrable_path in '' existing; do
    terrable_mapping="$(run_aws apigatewayv2 get-api-mappings --domain-name "$TERRABLE_TEST_DOMAIN_NAME" --query "Items[?(ApiMappingKey || '')=='$terrable_path'].[ApiId,Stage]" --output text)"
    read -r terrable_api terrable_actual_stage <<< "$terrable_mapping"
    terrable_expected_id="$terrable_managed_id"
    [[ -z "$terrable_path" ]] || terrable_expected_id="$terrable_existing_id"
    [[ "$terrable_api" == "$terrable_expected_id" && "$terrable_actual_stage" == "$terrable_stage" ]] || { echo "Unexpected HTTP API mapping: $terrable_mapping" >&2; exit 1; }
  done
else
  terrable_expected_type=REGIONAL
  terrable_query='[regionalDomainName,regionalHostedZoneId,regionalCertificateArn,endpointConfiguration.types[0],securityPolicy]'
  if [[ "$terrable_api_version" == v1-edge ]]; then
    terrable_expected_type=EDGE
    terrable_query='[distributionDomainName,distributionHostedZoneId,certificateArn,endpointConfiguration.types[0],securityPolicy]'
  fi
  terrable_details="$(run_aws apigateway get-domain-name --domain-name "$TERRABLE_TEST_DOMAIN_NAME" --query "$terrable_query" --output text)"
  for terrable_path in '(none)' existing; do
    terrable_mapping="$(run_aws apigateway get-base-path-mapping --domain-name "$TERRABLE_TEST_DOMAIN_NAME" --base-path "$terrable_path" --query '[restApiId,stage]' --output text)"
    read -r terrable_api terrable_actual_stage <<< "$terrable_mapping"
    terrable_expected_id="$terrable_managed_id"
    [[ "$terrable_path" == '(none)' ]] || terrable_expected_id="$terrable_existing_id"
    [[ "$terrable_api" == "$terrable_expected_id" && "$terrable_actual_stage" == default ]] || { echo "Unexpected REST API mapping: $terrable_mapping" >&2; exit 1; }
  done
fi
read -r terrable_target terrable_zone terrable_arn terrable_type terrable_tls <<< "$terrable_details"
[[ -n "$terrable_target" && "$terrable_target" != None && -n "$terrable_zone" && "$terrable_zone" != None && "$terrable_arn" == "$terrable_certificate" && "$terrable_type" == "$terrable_expected_type" && "$terrable_tls" == TLS_1_2 ]] || { echo "Unexpected domain configuration: $terrable_details" >&2; exit 1; }
terrable_output_target="$(run_terraform output -raw -state=/state/terraform.tfstate target_domain_name)"
terrable_output_zone="$(run_terraform output -raw -state=/state/terraform.tfstate domain_hosted_zone_id)"
[[ "$terrable_target" == "$terrable_output_target" && "$terrable_zone" == "$terrable_output_zone" ]] || { echo "DNS outputs differ from AWS domain details." >&2; exit 1; }
# Verify TLS/SNI and both mappings without creating or changing a public DNS alias.
for terrable_path in '' existing; do
  terrable_body="$(curl --silent --show-error --fail --retry 30 --retry-all-errors --retry-delay 10 --max-time 30 --connect-to "$TERRABLE_TEST_DOMAIN_NAME:443:$terrable_target:443" "https://$TERRABLE_TEST_DOMAIN_NAME/$terrable_path")"
  [[ "$terrable_body" == custom-domain-ok ]] || { echo "Unexpected custom-domain response: $terrable_body" >&2; exit 1; }
done
run_terraform plan -detailed-exitcode -input=false -no-color -state=/state/terraform.tfstate -out=/state/no-drift.tfplan
run_terraform destroy -auto-approve -input=false -no-color -state=/state/terraform.tfstate
terrable_may_have_state=false
# Listing independently proves removal without treating permission/network errors as absence.
if [[ "$terrable_api_version" == v2 ]]; then
  terrable_remaining="$(run_aws apigatewayv2 get-domain-names --query "Items[?DomainName=='$TERRABLE_TEST_DOMAIN_NAME'].DomainName" --output text)"
else
  terrable_remaining="$(run_aws apigateway get-domain-names --query "items[?domainName=='$TERRABLE_TEST_DOMAIN_NAME'].domainName" --output text)"
fi
[[ -z "$terrable_remaining" ]] || { echo "Custom domain survived destroy." >&2; exit 1; }
echo "PASS: real-AWS $terrable_api_version custom-domain lifecycle."
