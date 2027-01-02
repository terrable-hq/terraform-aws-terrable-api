import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';

// Exercise the real shell lifecycle without starting an emulator. In particular,
// a failed apply followed by a failed destroy must leave recovery state intact.
function failedApply(destroyFails) {
  const dir = mkdtempSync(join(tmpdir(), 'floci-runner-'));
  const root = join(dir, 'repo');
  mkdirSync(root);
  for (const path of ['scripts', 'tests/integration/floci', '.terraform-version', '.bruno-image']) {
    cpSync(resolve(path), join(root, path), { recursive: true });
  }
  const engine = join(dir, 'docker');
  writeFileSync(engine, `#!/usr/bin/env bash
set -eu
printf '%s\\n' "$*" >> "$MOCK_DIR/calls"
for arg in "$@"; do
  case "$arg" in
    */terrable-floci.*:/state*) printf '%s' "\${arg%%:/state*}" > "$MOCK_DIR/state-dir" ;;
  esac
done
case " $* " in
  *' apply '*) exit 43 ;;
  *' destroy '*) exit "$MOCK_DESTROY_STATUS" ;;
esac
`, { mode: 0o755 });
  const result = spawnSync('bash', [join(root, 'scripts/test-floci.sh'), 'handler-timeouts'], {
    env: { ...process.env, TERRABLE_CONTAINER_ENGINE: engine, MOCK_DIR: dir, MOCK_DESTROY_STATUS: destroyFails ? '44' : '0' },
    encoding: 'utf8',
  });
  const stateDir = readFileSync(join(dir, 'state-dir'), 'utf8');
  try {
    assert.notEqual(result.status, 0, result.stdout + result.stderr);
    assert.equal(existsSync(stateDir), destroyFails, result.stdout + result.stderr);
    const calls = readFileSync(join(dir, 'calls'), 'utf8');
    assert.equal(calls.includes('rm --force --volumes'), !destroyFails, calls);
    if (destroyFails) assert.match(result.stderr, /state retained/);
  } finally {
    rmSync(stateDir, { recursive: true, force: true });
    rmSync(dir, { recursive: true, force: true });
  }
}

test('failed destroy retains state and emulator for every fixture', () => failedApply(true));
test('successful destroy cleans up after a failed apply and preserves failure status', () => failedApply(false));

const awsCliDigest = 'sha256:72180b996fad939e764434d9a69a9512ed699a061cd5db198feeb2e9533fd750';
const primaryCliImage = `public.ecr.aws/aws-cli/aws-cli:2.36.14@${awsCliDigest}`;
const mirrorCliImage = `docker.io/amazon/aws-cli:2.36.14@${awsCliDigest}`;

// Run the real runner with a tiny fixture so these assertions exercise startup
// and failure handling independently of API behavior or an external registry.
function imageScenario(settings, inspect, scenario = 'handler-timeouts') {
  const dir = mkdtempSync(join(tmpdir(), 'floci-image-runner-'));
  writeFileSync(join(dir, 'calls'), '');
  const root = join(dir, 'repo');
  mkdirSync(root);
  for (const path of ['scripts', 'tests/integration/floci', '.terraform-version', '.bruno-image']) {
    cpSync(resolve(path), join(root, path), { recursive: true });
  }
  writeFileSync(join(root, 'tests/integration/floci/handler_timeouts/test.sh'), `
configure_timeouts() {
  fixture_test=probe_image_lifecycle
  if [[ "$MOCK_PREPARE_FAILURE" == 1 ]]; then fixture_prepare=fail_prepare; fi
}
fail_prepare() {
  printf '%s' "$terrable_state_dir" > "$MOCK_DIR/state-dir"
  return 59
}
probe_image_lifecycle() {
  run_aws apigatewayv2 get-api --api-id "$terrable_api_id" --endpoint-url http://floci:4566 >/dev/null
  return "$MOCK_ASSERTION_STATUS"
}
`);
  const engine = join(dir, 'docker');
  writeFileSync(engine, `#!/usr/bin/env bash
set -eu
printf '%s\\n' "$*" >> "$MOCK_DIR/calls"
if [[ "$1" == build ]]; then exit 58; fi
if [[ "$1" == network && "$2" == create ]]; then
  echo "$3" > "$MOCK_DIR/network"
  exit "$MOCK_NETWORK_STATUS"
fi
if [[ "$1" == ps || "$1 $2" == 'volume ls' ]]; then
  network="$(cat "$MOCK_DIR/network")"
  if [[ "$1" == ps ]]; then
    echo "floci-aws-$network-echo"
    echo "floci-aws-other-echo"
  else
    echo "floci-aws-$network-code-echo"
    echo "floci-aws-other-code-echo"
  fi
  exit 0
fi
image_source=
for arg in "$@"; do
  case "$arg" in
    */terrable-floci.*:/state*) printf '%s' "\${arg%%:/state*}" > "$MOCK_DIR/state-dir" ;;
    public.ecr.aws/aws-cli/aws-cli:*) image_source=primary ;;
    docker.io/amazon/aws-cli:*) image_source=mirror ;;
  esac
done
image_is_cached() {
  if [[ "$image_source" == primary ]]; then
    [[ "$MOCK_PRIMARY_CACHED" == 1 || -e "$MOCK_DIR/pulled-primary" ]]
  else
    [[ "$MOCK_MIRROR_CACHED" == 1 || -e "$MOCK_DIR/pulled-mirror" ]]
  fi
}
if [[ "$1" == image && "$2" == inspect ]]; then
  image_is_cached
  exit "$?"
fi
if [[ "$1" == pull ]]; then
  if [[ "$image_source" == primary ]]; then status="$MOCK_PRIMARY_PULL_STATUS"; else status="$MOCK_MIRROR_PULL_STATUS"; fi
  if [[ "$status" != 0 ]]; then
    echo 'pull failed: registry unavailable' >&2
    exit "$status"
  fi
  touch "$MOCK_DIR/pulled-$image_source"
  exit 0
fi
if [[ "$1" == run && -n "$image_source" ]]; then
  if ! image_is_cached; then
    echo 'implicit image pull failed' >&2
    exit 125
  fi
  case " $* " in
    *' --version '*) echo 'aws-cli/2.36.14'; exit 0 ;;
  esac
  exit "$MOCK_CLI_STATUS"
fi
case " $* " in
  *' output '*) echo test-api ;;
esac
`, { mode: 0o755 });
  try {
    const result = spawnSync('bash', [join(root, 'scripts/test-floci.sh'), scenario], {
      env: {
        ...process.env,
        TERRABLE_CONTAINER_ENGINE: engine,
        TERRABLE_PROVIDER_CACHE_DIR: '',
        TERRABLE_FLOCI_IMAGE: '',
        MOCK_DIR: dir,
        MOCK_NETWORK_STATUS: '0',
        MOCK_PRIMARY_CACHED: '0',
        MOCK_MIRROR_CACHED: '0',
        MOCK_PRIMARY_PULL_STATUS: '0',
        MOCK_MIRROR_PULL_STATUS: '0',
        MOCK_CLI_STATUS: '0',
        MOCK_ASSERTION_STATUS: '0',
        MOCK_PREPARE_FAILURE: '0',
        ...settings,
      },
      encoding: 'utf8',
    });
    const calls = readFileSync(join(dir, 'calls'), 'utf8').trim().split('\n');
    inspect({ result, calls, dir, diagnostic: result.stdout + result.stderr + '\n' + calls.join('\n') });
  } finally {
    const statePath = join(dir, 'state-dir');
    if (existsSync(statePath)) rmSync(readFileSync(statePath, 'utf8'), { recursive: true, force: true });
    rmSync(dir, { recursive: true, force: true });
  }
}

function assertBeforeInfrastructure(calls, readyCall) {
  const ready = calls.indexOf(readyCall);
  assert.ok(ready >= 0, `Missing CLI image preparation: ${readyCall}\n${calls.join('\n')}`);
  for (const boundary of ['network create ', 'run --detach ', ' apply ']) {
    const index = calls.findIndex((call) => call.includes(boundary));
    assert.ok(index > ready, `CLI image preparation must precede ${boundary}\n${calls.join('\n')}`);
  }
}

test('cached pinned CLI image is checked before infrastructure and skips pulls', () => {
  imageScenario({ MOCK_PRIMARY_CACHED: '1' }, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 0, diagnostic);
    assertBeforeInfrastructure(calls, `image inspect ${primaryCliImage}`);
    assert.equal(calls.filter((call) => call.startsWith('pull ')).length, 0, diagnostic);
    assert.equal(calls.filter((call) => call.includes(`${primaryCliImage} apigatewayv2 get-api`)).length, 1, diagnostic);
  });
});

test('missing CLI image is pulled once before infrastructure', () => {
  imageScenario({}, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 0, diagnostic);
    assertBeforeInfrastructure(calls, `pull ${primaryCliImage}`);
    assert.deepEqual(calls.filter((call) => call.startsWith('pull ')), [`pull ${primaryCliImage}`], diagnostic);
  });
});

test('failed primary pull uses the cached pinned official mirror without pulling it', () => {
  imageScenario({ MOCK_PRIMARY_PULL_STATUS: '125', MOCK_MIRROR_CACHED: '1' }, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 0, diagnostic);
    assertBeforeInfrastructure(calls, `image inspect ${mirrorCliImage}`);
    assert.deepEqual(calls.filter((call) => call.startsWith('pull ')), [`pull ${primaryCliImage}`], diagnostic);
    assert.equal(calls.filter((call) => call.includes(`${mirrorCliImage} apigatewayv2 get-api`)).length, 1, diagnostic);
  });
});

test('failed primary pull falls back once to the pinned official mirror before infrastructure', () => {
  imageScenario({ MOCK_PRIMARY_PULL_STATUS: '125' }, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 0, diagnostic);
    assertBeforeInfrastructure(calls, `pull ${mirrorCliImage}`);
    assert.deepEqual(calls.filter((call) => call.startsWith('pull ')), [`pull ${primaryCliImage}`, `pull ${mirrorCliImage}`], diagnostic);
    assert.equal(calls.filter((call) => call.includes(`${mirrorCliImage} apigatewayv2 get-api`)).length, 1, diagnostic);
  });
});

test('both CLI image pulls failing exits before creating or deploying infrastructure', () => {
  imageScenario({ MOCK_PRIMARY_PULL_STATUS: '125', MOCK_MIRROR_PULL_STATUS: '125' }, ({ result, calls, diagnostic }) => {
    assert.notEqual(result.status, 0, diagnostic);
    assert.deepEqual(calls.filter((call) => call.startsWith('pull ')), [`pull ${primaryCliImage}`, `pull ${mirrorCliImage}`], diagnostic);
    assert.equal(calls.some((call) => call.startsWith('network create ') || call.startsWith('run --detach ') || call.includes(' apply ')), false, diagnostic);
  });
});

for (const [failure, settings, status] of [
  ['AWS CLI assertion', { MOCK_CLI_STATUS: '42' }, 42],
  ['fixture assertion', { MOCK_ASSERTION_STATUS: '45' }, 45],
]) {
  test(`${failure} failure is preserved without retrying or switching images`, () => {
    imageScenario({ MOCK_PRIMARY_CACHED: '1', ...settings }, ({ result, calls, diagnostic }) => {
      assert.equal(result.status, status, diagnostic);
      assert.equal(calls.filter((call) => call.includes(' apigatewayv2 get-api ')).length, 1, diagnostic);
      assert.equal(calls.filter((call) => call.startsWith('pull ')).length, 0, diagnostic);
      assert.equal(calls.some((call) => call.includes(mirrorCliImage)), false, diagnostic);
      assert.equal(calls.filter((call) => call.includes(' destroy ')).length, 1, diagnostic);
    });
  });
}

for (const language of ['rust', 'go', 'dotnet', 'java']) {
  for (const trigger of ['http-api', 'sqs']) {
    const scenario = `${language}-${trigger}`;
    test(`${scenario} builder failure stops before starting Floci`, () => {
      imageScenario({ MOCK_PRIMARY_CACHED: '1' }, ({ result, calls, diagnostic }) => {
        assert.equal(result.status, 58, diagnostic);
        assert.ok(calls.some(call => call.startsWith('build ') && call.endsWith('/' + language)), diagnostic);
        assert.ok(!calls.some(call => call.startsWith('network create ') || call.includes(' apply ')), diagnostic);
      }, scenario);
    });
  }
}

test('failed source staging removes the partial project before any deployment', () => {
  imageScenario({ MOCK_PRIMARY_CACHED: '1', MOCK_PREPARE_FAILURE: '1' }, ({ result, calls, dir, diagnostic }) => {
    assert.equal(result.status, 59, diagnostic);
    assert.equal(existsSync(readFileSync(join(dir, 'state-dir'), 'utf8')), false, diagnostic);
    assert.ok(!calls.some(call => call.startsWith('network create ') || call.includes(' apply ')), diagnostic);
  });
});

test('a network name collision leaves the existing deployment untouched', () => {
  imageScenario({ MOCK_PRIMARY_CACHED: '1', MOCK_NETWORK_STATUS: '55' }, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 55, diagnostic);
    assert.deepEqual(calls.filter(call => /^(?:rm |volume rm |network rm |logs )/.test(call)), []);
  });
});

test('the default Floci release cleans only its own Lambda containers and code volumes', () => {
  imageScenario({ MOCK_PRIMARY_CACHED: '1' }, ({ result, calls, diagnostic }) => {
    assert.equal(result.status, 0, diagnostic);
    const network = calls.find(call => call.startsWith('network create ')).split(' ')[2];
    const start = calls.find(call => call.startsWith('run --detach '));
    assert.match(start, /floci\/floci:2\.8\.0@sha256:[0-9a-f]{64}/);
    assert.ok(start.includes('FLOCI_DOCKER_HOST_OVERRIDE=floci'), start);
    for (const command of ['ps ', 'volume ls ']) {
      const list = calls.find(call => call.startsWith(command));
      assert.ok(list.includes('label=floci_emulator=floci-aws'), list);
      assert.ok(list.includes('label=floci_namespace=' + network), list);
    }
    assert.ok(calls.includes('rm --force --volumes floci-aws-' + network + '-echo'), diagnostic);
    assert.ok(calls.includes('volume rm floci-aws-' + network + '-code-echo'), diagnostic);
    assert.ok(!calls.some(call => call.includes('floci-aws-other-')), diagnostic);
  });
});
