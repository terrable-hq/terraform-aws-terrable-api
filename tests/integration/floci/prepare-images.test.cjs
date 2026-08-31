// Exercise the real preparation shell script with an isolated fake engine.
// A barrier makes sequential pulls fail; no network or Docker socket is needed.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { mkdtempSync, writeFileSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join, resolve } = require('node:path');
const { spawnSync } = require('node:child_process');

function run(images) {
  const dir = mkdtempSync(join(tmpdir(), 'terrable-preparation-'));
  try {
    const engine = join(dir, 'engine');
    const log = join(dir, 'events');
    writeFileSync(log, '');
    writeFileSync(engine, `#!/usr/bin/env node
const fs = require('node:fs');
const args = process.argv.slice(2);
const name = args.at(-1);
const log = process.env.TEST_EVENTS;
if (args[0] === 'image' && args[1] === 'inspect') process.exit(name === 'cached' ? 0 : 1);
if (args[0] !== 'pull') process.exit(99);
fs.appendFileSync(log, 'start:' + name + '\\n');
const deadline = Date.now() + 1500;
const poll = setInterval(() => {
  const started = fs.readFileSync(log, 'utf8').match(/start:/g) || [];
  if (started.length >= Number(process.env.TEST_PULLS)) {
    clearInterval(poll);
    setTimeout(() => {
      fs.appendFileSync(log, 'finish:' + name + '\\n');
      process.exit(name === 'broken' ? 17 : 0);
    }, name === 'broken' ? 0 : 100);
  } else if (Date.now() > deadline) process.exit(88);
}, 10);
`, { mode: 0o755 });
    const result = spawnSync('sh', [resolve(__dirname, '../../../scripts/prepare-test-images.sh'), ...images], {
      env: { ...process.env, TERRABLE_CONTAINER_ENGINE: engine, TEST_EVENTS: log,
        TEST_PULLS: String(images.filter(image => image !== 'cached').length) },
      encoding: 'utf8', timeout: 5000,
    });
    return { ...result, events: readFileSync(log, 'utf8').trim().split('\n').filter(Boolean) };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('uses an already-present image without pulling again', () => {
  const result = run(['cached']);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.events, []);
});

test('starts all missing image pulls concurrently and waits for each', () => {
  const result = run(['first', 'cached', 'second']);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.events.length, 4);
  assert.ok(result.events.slice(0, 2).every(event => event.startsWith('start:')));
  assert.ok(result.events.slice(2).every(event => event.startsWith('finish:')));
});

test('propagates a failed pull but still reaps all other pulls', () => {
  const result = run(['broken', 'second']);
  assert.equal(result.status, 1, result.stderr);
  assert.ok(result.events.includes('finish:broken'));
  assert.ok(result.events.includes('finish:second'));
});
