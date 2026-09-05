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
