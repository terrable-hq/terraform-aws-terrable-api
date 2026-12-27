#!/usr/bin/env bash
sqs_aws() { run_aws "$@" --endpoint-url http://floci:4566; }

assert_queue_depth() {
  local url="$1" expected="$2" counts visible inflight attempt
  for attempt in $(seq 1 10); do
    counts="$(sqs_aws sqs get-queue-attributes --queue-url "$url" \
      --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible \
      --query '[Attributes.ApproximateNumberOfMessages,Attributes.ApproximateNumberOfMessagesNotVisible]' --output text)"
    read -r visible inflight <<< "$counts"
    if [[ "$visible" == "$expected" && "$inflight" == 0 ]]; then return 0; fi
    sleep 1
  done
  echo "Queue $url expected $expected visible and 0 in flight, got $counts" >&2
  return 1
}
