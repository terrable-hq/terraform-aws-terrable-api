#!/usr/bin/env bash
configure_schedules() {
  fixture_test=test_schedules
}

assert_schedule_value() {
  if [[ "$1" != "$2" ]]; then
    echo "Unexpected $3: $1; expected $2" >&2
    return 1
  fi
}

test_schedules() {
  local frequent daily rule expression state arn input messages attempt
  frequent="$(run_terraform output -raw frequent_rule)"
  daily="$(run_terraform output -raw daily_rule)"
  arn="$(run_aws lambda get-function-configuration --function-name terrable-floci-schedules-Worker \
    --endpoint-url http://floci:4566 --query FunctionArn --output text)"
  assert_schedule_value "$(run_aws apigatewayv2 get-routes --api-id "$terrable_api_id" \
    --endpoint-url http://floci:4566 --query 'length(Items)' --output text)" 0 'HTTP route count'
  for rule in "$frequent" "$daily"; do
    if [[ "$rule" == "$frequent" ]]; then expression='rate(1 minute)'; state=ENABLED; input='{"marker":"scheduled-payload"}'
    else expression='cron(0 12 * * ? *)'; state=DISABLED; input=None; fi
    assert_schedule_value "$(run_aws events describe-rule --name "$rule" --endpoint-url http://floci:4566 \
      --query ScheduleExpression --output text)" "$expression" expression
    assert_schedule_value "$(run_aws events describe-rule --name "$rule" --endpoint-url http://floci:4566 \
      --query State --output text)" "$state" state
    assert_schedule_value "$(run_aws events list-targets-by-rule --rule "$rule" --endpoint-url http://floci:4566 \
      --query 'length(Targets)' --output text)" 1 'target count'
    assert_schedule_value "$(run_aws events list-targets-by-rule --rule "$rule" --endpoint-url http://floci:4566 \
      --query 'Targets[0].Arn' --output text)" "$arn" 'target ARN'
    assert_schedule_value "$(run_aws events list-targets-by-rule --rule "$rule" --endpoint-url http://floci:4566 \
      --query 'Targets[0].Input' --output text)" "$input" input
  done
  run_aws lambda get-policy --function-name terrable-floci-schedules-Worker \
    --endpoint-url http://floci:4566 --query Policy --output text > "$terrable_state_dir/policy.json"
  run_aws events describe-rule --name "$frequent" --endpoint-url http://floci:4566 \
    --query Arn --output text > "$terrable_state_dir/frequent-arn"
  run_aws events describe-rule --name "$daily" --endpoint-url http://floci:4566 \
    --query Arn --output text > "$terrable_state_dir/daily-arn"
  # Parse the independently fetched resource policy, including exact source scope.
  "$terrable_engine" run --rm --volume "$terrable_state_volume" \
    docker.io/library/node:22-bookworm-slim@sha256:83f487e0a63425e5b4d146fb5e5be574bcbe1b7b843d3ebafdd95eaf7767a7e5 \
    -e 'const fs=require("fs"),assert=require("assert/strict");
      const statements=JSON.parse(fs.readFileSync("/state/policy.json")).Statement;
      assert.equal(statements.length,2);
      const expected=["frequent","daily"].map(n=>fs.readFileSync(`/state/${n}-arn`,"utf8").trim()).sort();
      assert.deepEqual(statements.map(s=>s.Condition.ArnLike["AWS:SourceArn"]).sort(),expected);
      for(const s of statements){assert.equal(s.Principal.Service,"events.amazonaws.com");assert.equal(s.Action,"lambda:InvokeFunction");assert.equal(s.Effect,"Allow");}'
  record_phase scheduled_resources

  # No direct invoke or synthetic event: the timer must deliver the configured payload.
  for attempt in $(seq 1 24); do
    messages="$(run_aws logs filter-log-events --log-group-name /aws/lambda/terrable-floci-schedules-Worker \
      --endpoint-url http://floci:4566 --query 'events[].message' --output text)"
    if [[ "$messages" == *'"received":{"marker":"scheduled-payload"}'* ]]; then break; fi
    sleep 5
  done
  if [[ "$messages" != *'"received":{"marker":"scheduled-payload"}'* ]]; then
    echo 'Scheduled invocation did not deliver the payload within 120 seconds.' >&2
    return 1
  fi
  record_phase scheduled_invocation
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift

  terrable_environment_args=(--env TF_VAR_remove_schedules=true)
  run_terraform apply -auto-approve -input=false -no-color
  assert_schedule_value "$(run_aws events list-rules --endpoint-url http://floci:4566 --query 'length(Rules)' --output text)" 0 'remaining rules'
  assert_schedule_value "$(run_aws lambda get-function-configuration --function-name terrable-floci-schedules-Worker \
    --endpoint-url http://floci:4566 --query FunctionArn --output text)" "$arn" 'retained function ARN'
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase schedule_removal
}
