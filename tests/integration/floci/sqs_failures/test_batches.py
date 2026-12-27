"""Regression tests for the Lambda batch assertion used by the SQS fixture."""
import json
import subprocess
import sys
import unittest
from pathlib import Path


class BatchTests(unittest.TestCase):
    def check(self, *batches):
        sent = {"Successful": [{"Id": "good", "MessageId": "abc"}, {"Id": "poison", "MessageId": "xyz"}]}
        messages = [
            "BATCH " + json.dumps([{"id": key, "receives": count} for key, count in batch.items()])
            for batch in batches
        ]
        checker = Path(__file__).with_name("check-batches.py")
        return subprocess.run(
            [sys.executable, str(checker), "poison", json.dumps(sent), json.dumps(messages)],
            capture_output=True, text=True,
        )

    def test_retrying_poison_on_its_own_succeeds(self):
        result = self.check({"abc": 1, "xyz": 1}, {"xyz": 2})
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_duplicate_logs_and_unrelated_retries_are_allowed(self):
        initial = {"abc": 1, "xyz": 1}
        result = self.check(initial, initial, {"other": 2}, {"xyz": 2})
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_separate_deliveries_cannot_prove_partial_batch_handling(self):
        result = self.check({"abc": 1}, {"xyz": 1}, {"xyz": 2})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No shared first delivery", result.stderr)

    def test_redelivered_good_record_in_distinct_invocation_is_rejected(self):
        result = self.check({"abc": 1, "xyz": 1}, {"xyz": 2}, {"abc": 2})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Successful record abc retried", result.stderr)


if __name__ == "__main__":
    unittest.main()
