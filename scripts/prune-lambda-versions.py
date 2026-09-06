#!/usr/bin/env python3
"""Read Terrable's retention output from stdin; preview unless --execute is set."""

import argparse
import json
import re
import subprocess
import sys


def aws_cli(arn, operation, *args):
    # JSON output keeps AWS CLI automatic pagination enabled for both list calls.
    result = subprocess.run(
        ["aws", "lambda", operation, "--function-name", arn,
         "--region", arn.split(":")[3], "--output", "json", "--no-cli-pager", *args],
        check=True, capture_output=True, text=True,
    )
    return json.loads(result.stdout) if result.stdout.strip() else {}


def run(manifest, aws=aws_cli, execute=False):
    if not isinstance(manifest, list):
        raise ValueError("Expected the lambda_version_retention output as a JSON list")
    seen = set()
    for entry in manifest:
        if not isinstance(entry, dict):
            raise ValueError("Each retention target must be an object")
        arn, keep, deployed = (entry.get(k) for k in ("function_arn", "retain", "deployed_version"))
        if not isinstance(arn, str) or not re.fullmatch(
            r"arn:[a-z0-9-]+:lambda:[a-z0-9-]+:[0-9]{12}:function:[A-Za-z0-9_-]+", arn
        ) or arn in seen:
            raise ValueError("Expected unique, unqualified Lambda function ARNs")
        if type(keep) is not int or keep < 1:
            raise ValueError("retain must be a positive integer")
        if not isinstance(deployed, str) or not re.fullmatch(r"[1-9][0-9]*", deployed):
            raise ValueError("deployed_version must be a numbered published version")
        seen.add(arn)

    candidates = []
    # Finish all discovery before making any deletion requests.
    for entry in manifest:
        arn = entry["function_arn"]
        versions = aws(arn, "list-versions-by-function")["Versions"]
        numbers = sorted({int(v["Version"]) for v in versions if v["Version"] != "$LATEST"}, reverse=True)
        protected = {str(v) for v in numbers[:entry["retain"]]}
        protected.add(entry["deployed_version"])
        for alias in aws(arn, "list-aliases")["Aliases"]:
            protected.add(alias["FunctionVersion"])
            protected.update(alias.get("RoutingConfig", {}).get("AdditionalVersionWeights", {}))
        candidates.extend((arn, str(v)) for v in reversed(numbers) if str(v) not in protected)

    for arn, version in candidates:
        print(f"{'Delete' if execute else 'Would delete'} {arn}:{version}")
        if execute:
            # A qualifier is mandatory: an unqualified delete removes the function.
            # AWS also rejects deletion if an alias starts referencing this version.
            aws(arn, "delete-function", "--qualifier", version)
    return candidates


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--execute", action="store_true", help="Delete eligible versions; default is preview only")
    args = parser.parse_args()
    try:
        run(json.load(sys.stdin), execute=args.execute)
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        print(f"Pruning failed: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError):
            print(error.stderr, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
