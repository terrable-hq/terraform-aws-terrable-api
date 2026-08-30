# Sourced by test-floci.sh after readiness, using its independent AWS CLI client.
# Check the emulator's wire contract before trusting Terraform's no-drift result.
check_floci_readback() {
  local api_id resource_id actual failures=0
  api_id="$(run_aws apigateway create-rest-api --name readback-contract --query id --output text)"
  resource_id="$(run_aws apigateway get-resources --rest-api-id "$api_id" --query 'items[0].id' --output text)"
  run_aws apigateway put-method --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --authorization-type NONE >/dev/null
  run_aws apigateway put-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --type MOCK --timeout-in-millis 1234 >/dev/null
  actual="$(run_aws apigateway get-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --query timeoutInMillis --output text)"
  if [[ "$actual" != 1234 ]]; then
    echo "FAIL: integration timeout read-back was '$actual'; expected 1234." >&2
    failures=$((failures + 1))
  fi
  run_aws apigateway update-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --patch-operations op=replace,path=/timeoutInMillis,value=2345 >/dev/null
  actual="$(run_aws apigateway get-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --query timeoutInMillis --output text)"
  if [[ "$actual" != 2345 ]]; then
    echo "FAIL: updated integration timeout was '$actual'; expected 2345." >&2
    failures=$((failures + 1))
  fi
  run_aws apigateway put-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --type MOCK >/dev/null
  actual="$(run_aws apigateway get-integration --rest-api-id "$api_id" --resource-id "$resource_id" \
    --http-method GET --query timeoutInMillis --output text)"
  if [[ "$actual" != 29000 ]]; then
    echo "FAIL: default integration timeout was '$actual'; expected 29000." >&2
    failures=$((failures + 1))
  fi
  run_aws apigateway delete-rest-api --rest-api-id "$api_id"

  # ZIP with index.js exporting a minimal handler; this probe never invokes it.
  run_aws lambda create-function --cli-input-json \
    '{"FunctionName":"readback-contract","Runtime":"nodejs22.x","Handler":"index.handler","Role":"arn:aws:iam::000000000000:role/readback-contract","Code":{"ZipFile":"UEsDBBQAAAAAAAAAIVyYBrlFQQAAAEEAAAAIAAAAaW5kZXguanNleHBvcnRzLmhhbmRsZXIgPSBhc3luYyAoKSA9PiAoeyBzdGF0dXNDb2RlOiAyMDAsIGJvZHk6ICJvayIgfSk7ClBLAQIUAxQAAAAAAAAAIVyYBrlFQQAAAEEAAAAIAAAAAAAAAAAAAACAAQAAAABpbmRleC5qc1BLBQYAAAAAAQABADYAAABnAAAAAAA="}}' >/dev/null
  actual="$(run_aws lambda get-function-configuration --function-name readback-contract --query 'Environment == `null`' --output text)"
  if [[ "$actual" != True ]]; then
    echo "FAIL: unset Lambda environment was present; expected an absent field." >&2
    failures=$((failures + 1))
  fi
  run_aws lambda update-function-configuration --function-name readback-contract \
    --environment '{"Variables":{"READBACK_TEST":"present"}}' >/dev/null
  actual="$(run_aws lambda get-function --function-name readback-contract --query Configuration.Environment.Variables.READBACK_TEST --output text)"
  if [[ "$actual" != present ]]; then
    echo "FAIL: configured Lambda environment was '$actual'; expected present." >&2
    failures=$((failures + 1))
  fi
  run_aws lambda update-function-configuration --function-name readback-contract \
    --environment '{"Variables":{}}' >/dev/null
  actual="$(run_aws lambda get-function --function-name readback-contract --query 'Configuration.Environment == `null`' --output text)"
  if [[ "$actual" != True ]]; then
    echo "FAIL: cleared Lambda environment was present; expected an absent field." >&2
    failures=$((failures + 1))
  fi
  run_aws lambda delete-function --function-name readback-contract >/dev/null

  if [[ "$failures" != 0 ]]; then
    echo "Floci read-back contract failed ($failures checks)." >&2
    return 1
  fi
  echo "PASS: Floci preserves integration timeouts and omits only empty Lambda environments."
}

check_floci_readback
