#!/usr/bin/env bash
configure_sqs() {
  fixture_prepare=prepare_sqs_sources
  fixture_test=test_sqs
}
prepare_sqs_sources() {
  mkdir "$terrable_state_dir/src"
  cp "$terrable_root/tests/integration/floci/sqs/Worker.ts" "$terrable_state_dir/src/"
}
sqs_aws() { run_aws "$@" --endpoint-url http://floci:4566; }
test_sqs() {
  local key mapping_id queue_url queue_arn observed attempt delivered
  for key in Managed Existing; do
    mapping_id="$(run_terraform output -json mapping_ids | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$key")"
    queue_arn="$(run_terraform output -json queue_arns | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$key")"
    observed="$(sqs_aws lambda get-event-source-mapping --uuid "$mapping_id" --query EventSourceArn --output text)"
    [[ "$observed" == "$queue_arn" ]] || return 1
    observed="$(sqs_aws lambda get-event-source-mapping --uuid "$mapping_id" --query FunctionArn --output text)"
    [[ "$observed" == *:function:terrable-floci-sqs-Worker ]] || return 1
  done
  observed="$(sqs_aws iam get-role-policy --role-name terrable-floci-sqs-Worker --policy-name sqs --query PolicyDocument --output json)"
  python3 -c 'import json,sys; s=json.load(sys.stdin)["Statement"]; assert len(s)==1; assert set(s[0]["Action"])=={"sqs:ReceiveMessage","sqs:DeleteMessage","sqs:GetQueueAttributes"}; assert len(s[0]["Resource"])==2; assert all(":sqs:" in a and "*" not in a for a in s[0]["Resource"])' <<< "$observed"
  record_phase control_plane
  for key in 0 1; do
    queue_url="$(run_terraform output -json queue_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)[int(sys.argv[1])])' "$key")"
    observed="$(sqs_aws sqs get-queue-attributes --queue-url "$queue_url" --attribute-names VisibilityTimeout --query Attributes.VisibilityTimeout --output text)"
    if [[ "$key" == 0 ]]; then [[ "$observed" == 18 ]] || return 1; else [[ "$observed" == 30 ]] || return 1; fi
    sqs_aws sqs send-message --queue-url "$queue_url" --message-body "probe-$key-$terrable_run_id" >/dev/null
    delivered=false
    for attempt in $(seq 1 30); do
      observed="$(sqs_aws logs filter-log-events --log-group-name /aws/lambda/terrable-floci-sqs-Worker --query 'events[].message' --output text)"
      if [[ "$observed" == *"SQS_DELIVERED:probe-$key-$terrable_run_id"* ]]; then delivered=true; break; fi
      sleep 2
    done
    [[ "$delivered" == true ]] || { echo "SQS message was not delivered for queue $key" >&2; return 1; }
  done
  record_phase message_delivery
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
