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
# All resource addresses come from the public module outputs, as in caller code.
sqs_output() {
  python3 -c 'import json,sys; value=json.load(sys.stdin)
for key in sys.argv[1:]: value=value[key]
print(value)' "$@" <<< "$sqs_resources"
}
worker_output() {
  python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1" <<< "$worker_resources"
}
test_sqs() {
  local key mapping_id queue_url queue_arn observed attempt delivered sqs_resources worker_resources function_arn function_name log_group_name role_name
  sqs_resources="$(run_terraform output -json sqs)"
  worker_resources="$(run_terraform output -json worker)"
  function_arn="$(worker_output function_arn)"
  function_name="$(worker_output function_name)"
  log_group_name="$(worker_output log_group_name)"
  role_name="$(worker_output role_name)"
  observed="$(sqs_aws lambda get-function-configuration --function-name "$function_name" --query Role --output text)"
  [[ "$observed" == "$(worker_output role_arn)" ]] || return 1
  observed="$(sqs_aws iam get-role --role-name "$role_name" --query Role.Arn --output text)"
  [[ "$observed" == "$(worker_output role_arn)" ]] || return 1
  for key in orders refunds ordered; do
    mapping_id="$(sqs_output "$key" event_source_mapping_id)"
    queue_arn="$(sqs_output "$key" queue_arn)"
    observed="$(sqs_aws lambda get-event-source-mapping --uuid "$mapping_id" --output json)"
    python3 -c '
import json, sys
mapping = json.load(sys.stdin)
queue, function, batch, uuid, arn = sys.argv[1:]
assert mapping["EventSourceArn"] == queue
assert mapping["FunctionArn"] == function
assert mapping["BatchSize"] == int(batch)
assert mapping["UUID"] == uuid
assert mapping["EventSourceMappingArn"] == arn and arn.endswith(":event-source-mapping:" + uuid)
' "$queue_arn" "$function_arn" "$([[ "$key" == orders ]] && echo 10 || echo 1)" \
      "$mapping_id" "$(sqs_output "$key" event_source_mapping_arn)" <<< "$observed"
  done
  observed="$(sqs_aws iam get-role-policy --role-name "$role_name" --policy-name sqs --query PolicyDocument --output json)"
  python3 -c 'import json,sys; s=json.load(sys.stdin)["Statement"]; assert len(s)==1; assert set(s[0]["Action"])=={"sqs:ReceiveMessage","sqs:DeleteMessage","sqs:GetQueueAttributes"}; assert set(s[0]["Resource"])==set(sys.argv[1:])' "$(sqs_output orders queue_arn)" "$(sqs_output refunds queue_arn)" "$(sqs_output ordered queue_arn)" <<< "$observed"
  queue_url="$(sqs_output orders queue_url)"
  observed="$(sqs_aws sqs get-queue-attributes --queue-url "$queue_url" --attribute-names RedrivePolicy --query Attributes.RedrivePolicy --output text)"
  python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["maxReceiveCount"]==5; assert p["deadLetterTargetArn"]==sys.argv[1]' "$(sqs_output orders dead_letter_queue arn)" <<< "$observed"
  observed="$(sqs_aws sqs get-queue-attributes --queue-url "$(sqs_output orders dead_letter_queue url)" --attribute-names QueueArn MessageRetentionPeriod --output json)"
  python3 -c 'import json,sys; a=json.load(sys.stdin)["Attributes"]; assert a["QueueArn"]==sys.argv[1]; assert a["MessageRetentionPeriod"]=="1209600"' "$(sqs_output orders dead_letter_queue arn)" <<< "$observed"
  queue_url="$(sqs_output ordered queue_url)"
  observed="$(sqs_aws sqs get-queue-attributes --queue-url "$queue_url" --attribute-names QueueArn FifoQueue ContentBasedDeduplication DeduplicationScope FifoThroughputLimit RedrivePolicy --output json)"
  python3 -c 'import json,sys; a=json.load(sys.stdin)["Attributes"]; assert a["QueueArn"]==sys.argv[1]; assert a["QueueArn"].endswith("-ordered.fifo"); assert a["FifoQueue"]=="true"; assert a["DeduplicationScope"]=="messageGroup"; assert a["FifoThroughputLimit"]=="perMessageGroupId"; assert a["ContentBasedDeduplication"]=="true"; p=json.loads(a["RedrivePolicy"]); assert p["deadLetterTargetArn"]==sys.argv[2]; assert p["maxReceiveCount"]==5' "$(sqs_output ordered queue_arn)" "$(sqs_output ordered dead_letter_queue arn)" <<< "$observed"
  observed="$(sqs_aws sqs get-queue-attributes --queue-url "$(sqs_output ordered dead_letter_queue url)" --attribute-names QueueArn FifoQueue DeduplicationScope FifoThroughputLimit MessageRetentionPeriod --output json)"
  python3 -c 'import json,sys; a=json.load(sys.stdin)["Attributes"]; assert a["QueueArn"]==sys.argv[1]; assert a["QueueArn"].endswith("-ordered-dlq.fifo"); assert a["FifoQueue"]=="true"; assert a["DeduplicationScope"]=="messageGroup"; assert a["FifoThroughputLimit"]=="perMessageGroupId"; assert a["MessageRetentionPeriod"]=="1209600"' "$(sqs_output ordered dead_letter_queue arn)" <<< "$observed"
  record_phase control_plane
  for key in orders refunds ordered; do
    if [[ "$key" == refunds ]]; then queue_url="$(run_terraform output -raw existing_queue_url)"; else queue_url="$(sqs_output "$key" queue_url)"; fi
    observed="$(sqs_aws sqs get-queue-attributes --queue-url "$queue_url" --attribute-names VisibilityTimeout --query Attributes.VisibilityTimeout --output text)"
    if [[ "$key" == refunds ]]; then [[ "$observed" == 30 ]] || return 1; else [[ "$observed" == 18 ]] || return 1; fi
    if [[ "$key" == ordered ]]; then
      sqs_aws sqs send-message --queue-url "$queue_url" --message-body "probe-$key-$terrable_run_id" --message-group-id fifo-probe >/dev/null
    else
      sqs_aws sqs send-message --queue-url "$queue_url" --message-body "probe-$key-$terrable_run_id" >/dev/null
    fi
    delivered=false
    for attempt in $(seq 1 30); do
      observed="$(sqs_aws logs filter-log-events --log-group-name "$log_group_name" --query 'events[].message' --output text)"
      if [[ "$observed" == *"SQS_DELIVERED:probe-$key-$terrable_run_id"* ]]; then delivered=true; break; fi
      sleep 2
    done
    [[ "$delivered" == true ]] || { echo "SQS message was not delivered for queue $key" >&2; return 1; }
  done
  record_phase message_delivery
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
