"""Disposable pruning discovery/preview acceptance via independent AWS CLI reads."""

import importlib.util
import json
import os
import pathlib
import subprocess
import tempfile
import time
import uuid
import zipfile

root = pathlib.Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location("prune", root / "scripts/prune-lambda-versions.py")
prune = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prune)
engine = os.environ.get("TERRABLE_CONTAINER_ENGINE", "docker")
name = "terrable-prune-" + uuid.uuid4().hex[:10]
floci = "docker.io/floci/floci:1.7.0@sha256:bec9b9f749322444a57fb0f00d3e007ffd49015162361aab84ccecd9b4f5f8ed"
cli = "public.ecr.aws/aws-cli/aws-cli:2.36.14@sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750"


def command(*args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {result.stderr}")
    return result.stdout


(root / ".terrable").mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(prefix="prune-", dir=root / ".terrable") as directory:
    with zipfile.ZipFile(pathlib.Path(directory) / "function.zip", "w") as archive:
        archive.writestr("index.js", "exports.handler = async () => 'ok';")

    def aws(operation, *args):
        output = command(
            engine, "run", "--rm", "--network", name,
            "--volume", directory + ":/fixture:ro",
            "--env", "AWS_ACCESS_KEY_ID=test", "--env", "AWS_SECRET_ACCESS_KEY=test",
            cli, "lambda", operation, "--region", "us-east-1",
            "--endpoint-url", "http://floci:4566", "--output", "json", "--no-cli-pager", *args,
        )
        return json.loads(output) if output.strip() else {}

    command(engine, "network", "create", name)
    try:
        command(engine, "run", "-d", "--name", name, "--network", name, "--network-alias", "floci", floci)
        for attempt in range(30):
            try:
                aws("list-functions")
                break
            except RuntimeError:
                if attempt == 29:
                    raise
                time.sleep(1)
        result = aws("create-function", "--function-name", "retention-test", "--runtime", "nodejs22.x",
                     "--role", "arn:aws:iam::000000000000:role/test", "--handler", "index.handler",
                     "--zip-file", "fileb:///fixture/function.zip")
        arn = result["FunctionArn"]
        versions = []
        for index in range(6):
            aws("update-function-configuration", "--function-name", arn, "--description", str(index))
            versions.append(aws("publish-version", "--function-name", arn)["Version"])
        assert len(set(versions)) == 6, versions
        aws("create-alias", "--function-name", arn, "--name", "protected",
            "--function-version", versions[0], "--routing-config",
            json.dumps({"AdditionalVersionWeights": {versions[1]: 0.1}}))
        manifest = [{"function_arn": arn, "retain": 2, "deployed_version": versions[-1]}]

        def adapter(function_arn, operation, *args):
            return aws(operation, "--function-name", function_arn, *args)

        def existing():
            return {v["Version"] for v in aws("list-versions-by-function", "--function-name", arn)["Versions"]}

        expected = [(arn, v) for v in versions[2:4]]
        assert prune.run(manifest, adapter) == expected
        assert existing() == {"$LATEST", *versions}, "Preview changed deployed versions"
        # Floci 1.7.0 deletes the entire function on DeleteFunction with a
        # qualifier. Do not pretend this emulator verifies AWS version deletion.
        print("PASS: independent AWS reads confirm discovery, alias protection and non-mutating preview")
    finally:
        command(engine, "rm", "-f", name)
        command(engine, "network", "rm", name)
