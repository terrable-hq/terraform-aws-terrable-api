import importlib.util
import pathlib
import unittest
from unittest.mock import patch
from types import SimpleNamespace

spec = importlib.util.spec_from_file_location(
    "prune", pathlib.Path(__file__).resolve().parents[2] / "scripts/prune-lambda-versions.py"
)
prune = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prune)

ARN = "arn:aws:lambda:eu-west-2:123456789012:function:example"


class PruningTests(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.versions = ["$LATEST", "1", "2", "3", "4", "9", "10", "11"]
        self.aliases = [{"FunctionVersion": "2", "RoutingConfig": {"AdditionalVersionWeights": {"3": 0.1}}}]

    def aws(self, arn, operation, *args):
        self.assertEqual(arn, ARN)
        self.calls.append((operation, args))
        if operation == "list-versions-by-function":
            return {"Versions": [{"Version": v} for v in self.versions]}
        if operation == "list-aliases":
            return {"Aliases": self.aliases}
        if operation == "delete-function":
            self.versions.remove(args[1])
        return {}

    def manifest(self, keep=2, version="11"):
        return [{"function_arn": ARN, "retain": keep, "deployed_version": version}]

    def test_preview_sorts_numerically_and_protects_all_alias_targets(self):
        self.assertEqual(prune.run(self.manifest(), self.aws), [(ARN, "1"), (ARN, "4"), (ARN, "9")])
        self.assertFalse(any(c[0] == "delete-function" for c in self.calls))

    def test_execute_only_deletes_qualified_versions(self):
        prune.run(self.manifest(), self.aws, execute=True)
        self.assertEqual([c[1] for c in self.calls if c[0] == "delete-function"],
                         [("--qualifier", "1"), ("--qualifier", "4"), ("--qualifier", "9")])

    def test_preserves_deployed_version_outside_window(self):
        self.assertNotIn((ARN, "1"), prune.run(self.manifest(version="1"), self.aws))

    def test_rejects_invalid_manifest_before_any_aws_call(self):
        for keep in [0, -1, 1.5, True, None]:
            with self.assertRaises(ValueError):
                prune.run(self.manifest() + self.manifest(keep=keep), self.aws, execute=True)
        self.assertEqual(self.calls, [])

    def test_rejects_qualified_arn_and_latest_deployment(self):
        for field, value in [("function_arn", ARN + ":1"), ("deployed_version", "$LATEST")]:
            manifest = self.manifest()
            manifest[0][field] = value
            with self.assertRaises(ValueError):
                prune.run(manifest, self.aws, execute=True)
        self.assertEqual(self.calls, [])

    def test_empty_manifest_is_noop(self):
        self.assertEqual(prune.run([], self.aws, execute=True), [])
        self.assertEqual(self.calls, [])

    def test_repeat_cleanup_is_noop(self):
        prune.run(self.manifest(), self.aws, execute=True)
        self.assertEqual(prune.run(self.manifest(), self.aws, execute=True), [])

    def test_read_failure_aborts_before_deletion(self):
        def failing(arn, operation, *args):
            if operation == "list-aliases":
                raise RuntimeError("access denied")
            return self.aws(arn, operation, *args)
        with self.assertRaises(RuntimeError):
            prune.run(self.manifest(), failing, execute=True)
        self.assertFalse(any(c[0] == "delete-function" for c in self.calls))

    def test_aws_cli_uses_arn_region_and_automatic_json_pagination(self):
        with patch.object(prune.subprocess, "run", return_value=SimpleNamespace(stdout='{"Versions": []}')) as call:
            self.assertEqual(prune.aws_cli(ARN, "list-versions-by-function"), {"Versions": []})
        self.assertEqual(call.call_args.args[0], [
            "aws", "lambda", "list-versions-by-function", "--function-name", ARN,
            "--region", "eu-west-2", "--output", "json", "--no-cli-pager",
        ])
        self.assertTrue(call.call_args.kwargs["check"])

    def test_deletion_error_stops_remaining_deletions(self):
        def failing(arn, operation, *args):
            result = self.aws(arn, operation, *args)
            if operation == "delete-function":
                raise RuntimeError("alias changed during cleanup")
            return result
        with self.assertRaises(RuntimeError):
            prune.run(self.manifest(), failing, execute=True)
        self.assertEqual(len([c for c in self.calls if c[0] == "delete-function"]), 1)


if __name__ == "__main__":
    unittest.main()
