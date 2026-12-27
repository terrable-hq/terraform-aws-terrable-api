#!/usr/bin/env bash
source "$terrable_root/tests/integration/floci/sqs/common.sh"

configure_sqs_failures() {
  fixture_test=test_sqs_failures
}

assert_batch_retry() {
  local mode="$1" sent="$2" logs="$3" messages attempt
  for attempt in $(seq 1 12); do
    messages="$(sqs_aws logs filter-log-events --log-group-name "$logs" --query 'events[].message' --output json)"
    if python3 "$terrable_root/tests/integration/floci/sqs_failures/check-batches.py" \
      "$mode" "$sent" "$messages" 2>"$terrable_state_dir/check.err"; then return 0; fi
    sleep 2
  done
  cat "$terrable_state_dir/check.err" >&2
  return 1
}

test_sqs_failures() {
  local mapping_id queue_url dlq_url logs result mode sent observed
  mapping_id="$(run_terraform output -raw mapping_id)"
  queue_url="$(run_terraform output -raw queue_url)"
  dlq_url="$(run_terraform output -raw dlq_url)"
  logs="$(run_terraform output -raw logs)"
  result="$(sqs_aws lambda get-event-source-mapping --uuid "$mapping_id" \
    --query '[State,BatchSize,FunctionResponseTypes[0]]' --output text)"
  if [[ "$result" != $'Enabled\t2\tReportBatchItemFailures' ]]; then
    echo "Unexpected SQS event mapping settings: $result" >&2
    return 1
  fi
  record_phase failure_mapping

  for mode in throw poison; do
    sent="$(sqs_aws sqs send-message-batch --queue-url "$queue_url" \
      --entries "Id=good,MessageBody=good" "Id=$mode,MessageBody=$mode" --output json)"
    assert_batch_retry "$mode" "$sent" "$logs"
    assert_queue_depth "$queue_url" 0
    if [[ "$mode" == throw ]]; then assert_queue_depth "$dlq_url" 0; fi
    record_phase "${mode}_retry"
  done

  # Verify the permanent failure's original message ID and body in the DLQ.
  assert_queue_depth "$dlq_url" 1
  observed="$(sqs_aws sqs receive-message --queue-url "$dlq_url" --wait-time-seconds 5 --output json)"
  python3 -c '
import json, sys
sent, received = json.loads(sys.argv[1]), json.loads(sys.argv[2] or "{}")
ids = {entry["Id"]: entry["MessageId"] for entry in sent["Successful"]}
messages = [(item["MessageId"], item["Body"]) for item in received.get("Messages", [])]
assert messages == [(ids["poison"], "poison")], (ids, messages)
' "$sent" "$observed"
  # Recheck after redrive so a later separate retry of the good record fails.
  assert_batch_retry poison "$sent" "$logs"
  record_phase dlq_delivery
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
