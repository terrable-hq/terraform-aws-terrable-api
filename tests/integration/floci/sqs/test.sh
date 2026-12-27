#!/usr/bin/env bash
source "$terrable_root/tests/integration/floci/sqs/common.sh"

configure_sqs() {
  fixture_prepare=prepare_sqs_sources
  fixture_test=test_sqs
}

prepare_sqs_sources() {
  mkdir "$terrable_state_dir/src"
  cp "$terrable_root/tests/integration/floci/sqs/Worker.ts" "$terrable_state_dir/src/"
}

# All resource addresses come from the public module outputs, as in caller code.
sqs_output() {
  python3 -c 'import json,sys; value=json.load(sys.stdin)
for key in sys.argv[1:]: value=value[key]
print(value)' "$@" <<< "$sqs_resources"
}

worker_output() {
  python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1" <<< "$worker_resources"
}

assert_worker_http() {
  local response
  response="$("$terrable_engine" run --rm --network "$terrable_network" --entrypoint wget \
    "$terrable_terraform_image" -qO- "${terrable_invoke_endpoint}worker")"
  [[ "$response" == "worker:GET" ]] || { echo "Unexpected worker response: $response" >&2; return 1; }
}

assert_mapping() {
  local key="$1" state="$2" id mapping
  id="$(sqs_output "$key" event_source_mapping_id)"
  mapping="$(sqs_aws lambda get-event-source-mapping --uuid "$id" --output json)"
  python3 -c '
import json, sys
m = json.load(sys.stdin)
key, queue, function, state, uuid, arn = sys.argv[1:]
assert m["EventSourceArn"] == queue, m
assert m["FunctionArn"] == function, m
assert m["BatchSize"] == (10 if key == "orders" else 1), m
assert m["UUID"] == uuid, m
assert m["EventSourceMappingArn"] == arn and arn.endswith(":event-source-mapping:" + uuid), m
assert m["State"] == state, m
assert m.get("FunctionResponseTypes", []) == (["ReportBatchItemFailures"] if key == "orders" else []), m
' "$key" "$(sqs_output "$key" queue_arn)" "$function_arn" "$state" "$id" \
      "$(sqs_output "$key" event_source_mapping_arn)" <<< "$mapping"
}

assert_consume_policy() {
  local policy
  policy="$(sqs_aws iam get-role-policy --role-name "$role_name" --policy-name sqs --query PolicyDocument --output json)"
  python3 -c '
import json, sys
statement, = json.load(sys.stdin)["Statement"]
assert statement["Effect"] == "Allow", statement
assert set(statement["Action"]) == {"sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"}, statement
assert set(statement["Resource"]) == set(sys.argv[1:]), statement
' "$@" <<< "$policy"
}

assert_managed_queue() {
  local key="$1" attributes dead_letters
  attributes="$(sqs_aws sqs get-queue-attributes --queue-url "$(sqs_output "$key" queue_url)" \
    --attribute-names QueueArn VisibilityTimeout RedrivePolicy FifoQueue ContentBasedDeduplication DeduplicationScope FifoThroughputLimit \
    --query Attributes --output json)"
  dead_letters="$(sqs_aws sqs get-queue-attributes --queue-url "$(sqs_output "$key" dead_letter_queue url)" \
    --attribute-names QueueArn MessageRetentionPeriod FifoQueue DeduplicationScope FifoThroughputLimit \
    --query Attributes --output json)"
  python3 -c '
import json, sys
key, arn, dlq_arn, attributes, dead_letters = sys.argv[1:]
queue, dlq = json.loads(attributes), json.loads(dead_letters)
assert queue["QueueArn"] == arn and queue["VisibilityTimeout"] == "18", queue
policy = json.loads(queue["RedrivePolicy"])
assert policy["maxReceiveCount"] == 5 and policy["deadLetterTargetArn"] == dlq_arn, policy
assert dlq["QueueArn"] == dlq_arn and dlq["MessageRetentionPeriod"] == "1209600", dlq
if key == "ordered":
    assert arn.endswith("-ordered.fifo") and dlq_arn.endswith("-ordered-dlq.fifo")
    assert queue["ContentBasedDeduplication"] == "true", queue
    for resource in (queue, dlq):
        assert resource["FifoQueue"] == "true", resource
        assert resource["DeduplicationScope"] == "messageGroup", resource
        assert resource["FifoThroughputLimit"] == "perMessageGroupId", resource
' "$key" "$(sqs_output "$key" queue_arn)" "$(sqs_output "$key" dead_letter_queue arn)" "$attributes" "$dead_letters"
}

assert_delivery() {
  local logs attempt
  for attempt in $(seq 1 30); do
    logs="$(sqs_aws logs filter-log-events --log-group-name "$log_group_name" --query 'events[].message' --output text)"
    if [[ "$logs" == *"SQS_DELIVERED:$1"* ]]; then
      if [[ $# -eq 1 ]]; then return 0; fi
      if [[ "$logs" == *"SQS_DELIVERED:$2"* ]]; then
        [[ "$logs" == *"SQS_DELIVERED:$1"*"SQS_DELIVERED:$2"* ]] || {
          echo "FIFO group was delivered out of order: $logs" >&2
          return 1
        }
        return 0
      fi
    fi
    sleep 2
  done
  echo "Missing SQS delivery for $*: $logs" >&2
  return 1
}

assert_detached() {
  local mappings arn
  mappings="$(sqs_aws lambda list-event-source-mappings --function-name "$function_arn" \
    --query 'EventSourceMappings[].UUID' --output json)"
  python3 -c 'import json,sys; ids=json.load(sys.stdin); assert sorted(ids) == sorted(sys.argv[1:]), ids' \
    "$(sqs_output orders event_source_mapping_id)" "$(sqs_output ordered event_source_mapping_id)" <<< "$mappings"
  assert_consume_policy "$(sqs_output orders queue_arn)" "$(sqs_output ordered queue_arn)"
  arn="$(sqs_aws sqs get-queue-attributes --queue-url "$refunds" --attribute-names QueueArn --query Attributes.QueueArn --output text)"
  [[ "$arn" == "$(sqs_output refunds queue_arn)" ]] || { echo "Existing queue disappeared after detaching" >&2; return 1; }
  assert_worker_http
}

test_sqs() {
  local observed sqs_resources worker_resources function_arn function_name log_group_name role_name
  local orders ordered refunds key message
  assert_http_api terrable-floci-sqs
  assert_worker_http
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
  assert_mapping orders Enabled
  assert_mapping refunds Enabled
  assert_mapping ordered Enabled
  assert_consume_policy "$(sqs_output orders queue_arn)" "$(sqs_output refunds queue_arn)" "$(sqs_output ordered queue_arn)"
  assert_managed_queue orders
  assert_managed_queue ordered
  orders="$(sqs_output orders queue_url)"
  ordered="$(sqs_output ordered queue_url)"
  refunds="$(run_terraform output -raw existing_queue_url)"
  observed="$(sqs_aws sqs get-queue-attributes --queue-url "$refunds" --attribute-names VisibilityTimeout \
    --query Attributes.VisibilityTimeout --output text)"
  [[ "$observed" == 30 ]] || { echo "Unexpected existing queue visibility: $observed" >&2; return 1; }
  record_phase control_plane

  # Pause two mappings and leave the standard queue running as a control.
  terrable_environment_args=(--env TF_VAR_phase=paused)
  run_terraform apply -auto-approve -input=false -no-color
  assert_worker_http
  assert_mapping refunds Disabled
  assert_mapping ordered Disabled
  assert_consume_policy "$(sqs_output orders queue_arn)" "$(sqs_output refunds queue_arn)" "$(sqs_output ordered queue_arn)"

  # Build a backlog while polling is disabled. A repeated body in the same
  # FIFO group must produce just two queued messages for these three sends.
  sqs_aws sqs send-message --queue-url "$refunds" --message-body "refund-$terrable_run_id" >/dev/null
  for message in first first second; do
    sqs_aws sqs send-message --queue-url "$ordered" --message-body "$message-$terrable_run_id" --message-group-id fifo-probe >/dev/null
  done
  sqs_aws sqs send-message --queue-url "$orders" --message-body "order-$terrable_run_id" >/dev/null
  assert_delivery "order-$terrable_run_id"
  assert_queue_depth "$orders" 0
  assert_queue_depth "$refunds" 1
  assert_queue_depth "$ordered" 2
  observed="$(sqs_aws logs filter-log-events --log-group-name "$log_group_name" --query 'events[].message' --output text)"
  if [[ "$observed" == *"SQS_DELIVERED:refund-"* || "$observed" == *"SQS_DELIVERED:first-"* || "$observed" == *"SQS_DELIVERED:second-"* ]]; then
    echo "Disabled mapping delivered a message: $observed" >&2
    return 1
  fi
  record_phase paused_backlog

  # Verify the same mappings resume and drain their backlogs. A log line
  # alone could come from an invocation that subsequently threw.
  terrable_environment_args=(--env TF_VAR_phase=active)
  run_terraform apply -auto-approve -input=false -no-color
  assert_worker_http
  assert_mapping refunds Enabled
  assert_mapping ordered Enabled
  assert_delivery "refund-$terrable_run_id"
  assert_delivery "first-$terrable_run_id" "second-$terrable_run_id"
  assert_queue_depth "$refunds" 0
  assert_queue_depth "$ordered" 0
  for key in orders ordered; do
    assert_queue_depth "$(sqs_output "$key" dead_letter_queue url)" 0
  done
  record_phase message_delivery
  run_terraform plan -detailed-exitcode -input=false -no-color

  # Remove only the existing input. Its caller-owned queue and the HTTP
  # endpoint must remain usable, and the worker must lose queue access.
  terrable_environment_args=(--env TF_VAR_phase=detached)
  run_terraform apply -auto-approve -input=false -no-color
  assert_detached
  sqs_aws sqs send-message --queue-url "$refunds" --message-body "detached-$terrable_run_id" >/dev/null
  assert_queue_depth "$refunds" 1
  record_phase queue_detached
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
