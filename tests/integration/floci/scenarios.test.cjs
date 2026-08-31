// Run the actual lifecycle shell entry point against a fake container engine.
// These tests verify orchestration, not AWS behaviour; real Floci runs remain required.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { mkdtempSync, cpSync, mkdirSync, writeFileSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join, resolve } = require('node:path');
const { spawnSync } = require('node:child_process');

function run(args, failure = '') {
  const dir = mkdtempSync(join(tmpdir(), 'terrable-scenarios-'));
  try {
    const root = resolve(__dirname, '../../..');
    for (const path of ['scripts', '.terraform-version', '.bruno-image', 'tests/integration/floci']) {
      mkdirSync(join(dir, path, '..'), { recursive: true });
      cpSync(join(root, path), join(dir, path), { recursive: true });
    }
    const engine = join(dir, 'engine');
    const events = join(dir, 'events');
    writeFileSync(events, '');
    writeFileSync(engine, `#!/usr/bin/env node
const fs = require('node:fs');
const args = process.argv.slice(2);
fs.appendFileSync(process.env.TEST_EVENTS, JSON.stringify(args) + '\\n');
const tf = args.findIndex(arg => arg.startsWith('docker.io/hashicorp/terraform:'));
if (tf >= 0 && !args.includes('--entrypoint')) {
  const command = args[tf + 1];
  if (command === 'output') console.log({api_id:'http-id', api_endpoint:'http://http-id', v1_api_id:'rest-id'}[args.at(-1)]);
  if (command === 'plan' && process.env.TEST_FAILURE === 'plan') process.exit(1);
  if (command === 'show') console.log(JSON.stringify({format_version:'1.2', complete:true, errored:false, resource_changes:[]}));
}
if (args.includes('get-api')) console.log('http-id\\tterrable-floci-test\\tHTTP\\thttp://http-id');
if (args.includes('get-integrations')) console.log('1\\tAWS_PROXY\\tPOST\\t1.0\\tarn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:000000000000:function:terrable-floci-test-TestHandler/invocations\\tintegration-id');
if (args.includes('get-routes')) {
  const method = args[args.indexOf('--query') + 1].match(/RouteKey=='(GET|POST|PUT) \\//)[1];
  console.log(method + ' /\\tNONE\\tintegrations/integration-id');
}
if (args.includes('get-stage')) console.log('$default\\tTrue');
if (args.includes('get-rest-api')) console.log('rest-id\\tterrable-floci-v1-test');
if (args.includes('get-resources')) console.log('root-id');
if (args.includes('get-method')) console.log(args[args.indexOf('--http-method') + 1] + '\\tNONE');
if (args.includes('get-function-configuration')) console.log(args.includes('CodeSha256') ? 'updated-hash' : 'nodejs22.x\\tindex.handler\\toriginal-hash');
if (args.includes('API Gateway V1') && process.env.TEST_FAILURE === 'bruno') process.exit(7);
`, { mode: 0o755 });
    const result = spawnSync('bash', [join(dir, 'scripts/test-floci.sh'), ...args], {
      env: { ...process.env, TERRABLE_CONTAINER_ENGINE: engine, TERRABLE_PROVIDER_CACHE_DIR: '',
        TERRABLE_BRUNO_REPORT_DIR: '', TEST_EVENTS: events, TEST_FAILURE: failure },
      encoding: 'utf8', timeout: 30000,
    });
    assert.ifError(result.error);
    return { ...result, events: readFileSync(events, 'utf8').trim().split('\n').filter(Boolean).map(JSON.parse) };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const calls = (result, command) => result.events.filter(args => args.includes(command));

test('HTTP scenario verifies routes, integration, stage, both HTTP runs and source updates', () => {
  const result = run(['http-api']);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(calls(result, 'get-api').length, 1);
  assert.equal(calls(result, 'get-rest-api').length, 0);
  assert.equal(calls(result, 'get-routes').length, 3);
  assert.equal(calls(result, 'get-integrations').length, 1);
  assert.equal(calls(result, 'get-stage').length, 1);
  assert.equal(calls(result, 'get-function-configuration').length, 2);
  assert.equal(calls(result, 'API Gateway V1').length, 2);
  assert.equal(calls(result, 'apply').length, 2);
  assert.equal(calls(result, 'plan').length, 2);
  assert.ok(calls(result, 'API Gateway V1').every(args => args.includes('base_url=http://floci:4566/restapis/http-id/$default/_user_request_/')));
  const reports = calls(result, 'API Gateway V1').flat().filter(arg => arg.endsWith(':/reports'));
  assert.ok(reports.every(path => path.includes('/floci/http-api/')));
  assert.equal(calls(result, 'destroy').length, 1);
  assert.ok(calls(result, 'apply')[0].includes('/workspace/tests/integration/floci/http_api'));
  assert.match(result.stdout, /http-api/);
});

test('REST scenario retains both Bruno runs, source update, both plans and destroy', () => {
  const result = run(['rest-api']);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(calls(result, 'get-api').length, 0);
  assert.equal(calls(result, 'get-method').length, 3);
  assert.equal(calls(result, 'get-function-configuration').length, 2);
  assert.equal(calls(result, 'API Gateway V1').length, 2);
  assert.equal(calls(result, 'apply').length, 2);
  assert.equal(calls(result, 'plan').length, 2);
  assert.equal(calls(result, 'destroy').length, 1);
  const reports = calls(result, 'API Gateway V1').flat().filter(arg => arg.endsWith(':/reports'));
  assert.ok(reports.every(path => path.includes('/floci/rest-api/')));
});

test('default local entry point runs both scenarios with isolated networks and state', () => {
  const result = run([]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(calls(result, 'get-api').length, 1);
  assert.equal(calls(result, 'get-rest-api').length, 1);
  const applies = calls(result, 'apply');
  assert.equal(applies.length, 4);
  const networks = new Set(applies.map(args => args[args.indexOf('--network') + 1]));
  const states = new Set(applies.flat().filter(arg => arg.endsWith(':/state')));
  assert.equal(networks.size, 2);
  assert.equal(states.size, 2);
});

test('rejects unknown scenarios before starting the container engine', () => {
  const result = run(['typo']);
  assert.equal(result.status, 2);
  assert.equal(result.events.length, 0);
});

for (const [scenario, failure] of [['http-api', 'plan'], ['http-api', 'bruno'], ['rest-api', 'bruno']]) {
  test(`${scenario} propagates ${failure} failures and still destroys`, () => {
    const result = run([scenario], failure);
    assert.notEqual(result.status, 0);
    assert.equal(calls(result, 'destroy').length, 1);
    assert.equal(calls(result, 'apply').length, 1);
  });
}
