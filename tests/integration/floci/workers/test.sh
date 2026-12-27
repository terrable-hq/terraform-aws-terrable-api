#!/usr/bin/env bash
source "$terrable_root/tests/integration/floci/language.sh"
source "$terrable_root/tests/integration/floci/sqs/common.sh"

configure_worker() {
  configure_language "${terrable_scenario%-sqs}" handlers
  fixture_prepare=prepare_worker
  fixture_test=test_worker
}

prepare_worker() {
  prepare_runtime_sources
  cp "$terrable_root/tests/integration/floci/workers/handlers/${entry_source##*/}" "$terrable_state_dir/src/$entry_source"
}

worker_aws() {
  sqs_aws "$@" --output text
}

verify_worker_events() {
  local prefix="$1" id trace body messages attempt
  trace="$terrable_run_id-$prefix"
  body='{"text":"café ☃","order":42}'
  id="$(worker_aws sqs send-message --queue-url "$queue_url" --message-body "$body" \
    --message-attributes "{\"trace\":{\"DataType\":\"String\",\"StringValue\":\"$trace\"}}" --query MessageId)"
  [[ -n "$id" && "$id" != None ]] || return 1

  # The timer runs once a minute. A log alone would also match a worker that
  # throws after processing, so require no visible or in-flight record.
  for attempt in $(seq 1 30); do
    messages="$(worker_aws logs filter-log-events --log-group-name "$log_group" --query 'events[].message')"
    if [[ "$messages" == *"QUEUE|$prefix|$id|$trace|$body"* && "$messages" == *"TIMER|$prefix|scheduled-payload"* ]]; then
      assert_queue_depth "$queue_url" 0
      echo "PASS: $language $prefix worker acknowledged $id with its attribute and Unicode body, and processed the scheduled payload."
      return
    fi
    sleep 4
  done
  echo "Missing $prefix queue or timer delivery for $id ($trace). Logs: $messages" >&2
  return 1
}

test_worker() {
  local queue_url log_group function_name mapping_id queue_arn config runtime handler arn binding
  queue_url="$(run_terraform output -raw queue_url)"
  mapping_id="$(run_terraform output -raw mapping_id)"
  function_name="terrable-floci-worker-Worker"
  log_group="/aws/lambda/$function_name"

  config="$(worker_aws lambda get-function-configuration --function-name "$function_name" --query '[Runtime,Handler,FunctionArn]')"
  read -r runtime handler arn <<< "$config"
  if [[ "$runtime" != "$expected_runtime" || "$handler" != "$expected_handler" ]]; then
    echo "Unexpected worker Lambda: $config" >&2
    return 1
  fi
  queue_arn="$(worker_aws sqs get-queue-attributes --queue-url "$queue_url" --attribute-names QueueArn --query Attributes.QueueArn)"
  binding="$(worker_aws lambda get-event-source-mapping --uuid "$mapping_id" --query '[EventSourceArn,FunctionArn,State]')"
  if [[ "$binding" != "$queue_arn"$'\t'"$arn"$'\tEnabled' ]]; then
    echo "Unexpected worker mapping: $binding" >&2
    return 1
  fi
  record_phase worker_configuration

  verify_worker_events bundled
  record_phase initial_events
  cp "$updated_message" "$terrable_state_dir/src/$message_path"
  run_terraform apply -auto-approve -input=false -no-color
  record_phase source_update
  verify_worker_events updated
  record_phase updated_events
  run_terraform plan -detailed-exitcode -input=false -no-color
  record_phase no_drift
}
