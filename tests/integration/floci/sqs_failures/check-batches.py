"""Correlate the worker's batch logs with IDs allocated by SendMessageBatch."""
import json
import sys

mode = sys.argv[1]
sent, messages = map(json.loads, sys.argv[2:])
ids = {item["Id"]: item["MessageId"] for item in sent["Successful"]}
assert set(ids) == {"good", mode}, sent

batches = []
for message in messages:
    if "BATCH " in message:
        records = json.loads(message.split("BATCH ", 1)[1])
        batches.append({item["id"]: item["receives"] for item in records})

# SendMessageBatch alone does not guarantee the IDs shared an invocation.
assert {value: 1 for value in ids.values()} in batches, f"No shared first delivery for {ids}: {batches}"
if mode == "throw":
    assert any("Intentional first-attempt batch failure" in line for line in messages), messages
    for message_id in ids.values():
        assert any(batch.get(message_id, 0) > 1 for batch in batches), f"No retry of {message_id}: {batches}"
else:
    good, poison = ids["good"], ids["poison"]
    # This isolated Floci run must not replay a successful companion in a
    # separate invocation. Unrelated deliveries and log duplicates are fine.
    assert not any(batch.get(good, 0) > 1 for batch in batches), f"Successful record {good} retried: {batches}"
    assert any(set(batch) == {poison} and batch[poison] > 1 for batch in batches), (
        f"No selective retry of {poison}: {batches}"
    )
