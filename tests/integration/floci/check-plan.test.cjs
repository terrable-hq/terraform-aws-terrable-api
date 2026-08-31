// Regression tests for the test-only stock-Floci plan assertion.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const path = require('node:path');

const integration = () => ({
  address: 'module.subject_v1.aws_api_gateway_integration.routes["GET /"]',
  mode: 'managed',
  type: 'aws_api_gateway_integration',
  change: {
    actions: ['update'],
    before: { timeout_milliseconds: 0, uri: 'unchanged' },
    after: { timeout_milliseconds: 29000, uri: 'unchanged' },
    after_unknown: {},
  },
});
const lambda = () => ({
  address: 'module.subject_v1.aws_lambda_function.handlers["TestHandler"]',
  mode: 'managed',
  type: 'aws_lambda_function',
  change: {
    actions: ['update'],
    // Captured from stock Floci 1.7.0 with AWS provider 6.57.1.
    before: { environment: [{ variables: null }], source_code_hash: 'unchanged' },
    after: { environment: [], source_code_hash: 'unchanged' },
    after_unknown: {},
  },
});
const plan = (resources = []) => ({
  format_version: '1.2', complete: true, errored: false,
  resource_changes: resources, output_changes: {},
});
function run(value) {
  return spawnSync(process.execPath, [path.join(__dirname, 'check-plan.cjs')], {
    input: JSON.stringify(value), encoding: 'utf8',
  });
}

test('accepts a clean plan', () => {
  const result = run(plan());
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /No changes/);
});

test('accepts and names only the two stock-Floci read-back differences', () => {
  const routes = ['GET', 'POST', 'PUT'].map(method => ({
    ...integration(),
    address: `module.subject_v1.aws_api_gateway_integration.routes["${method} /"]`,
  }));
  const result = run(plan([...routes, lambda()]));
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.match(/KNOWN FLOCI LIMITATION:/g).length, 4);
  assert.match(result.stdout, /timeout_milliseconds/);
  assert.match(result.stdout, /environment/);
  assert.match(result.stdout, /No unexpected drift/);
  assert.doesNotMatch(result.stdout, /PASS: No changes/);
});

test('accepts the same captured empty Lambda environment in the HTTP fixture', () => {
  const resource = lambda();
  resource.address = 'module.subject.aws_lambda_function.handlers["TestHandler"]';
  const result = run(plan([resource]));
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /KNOWN FLOCI LIMITATION: module.subject.aws_lambda_function/);
});

for (const [name, mutate] of [
  ['a source update', resource => { resource.change.after.source_code_hash = 'changed'; }],
  ['real environment variables', resource => { resource.change.before.environment[0].variables = { KEY: 'value' }; }],
  ['a different handler', resource => { resource.address = 'module.subject.aws_lambda_function.handlers["Other"]'; }],
]) {
  test(`rejects ${name} alongside the HTTP fixture environment difference`, () => {
    const resource = lambda();
    resource.address = 'module.subject.aws_lambda_function.handlers["TestHandler"]';
    mutate(resource);
    assert.equal(run(plan([resource])).status, 1);
  });
}

for (const [name, mutate] of [
  ['a different timeout', p => { p.resource_changes[0].change.after.timeout_milliseconds = 1234; }],
  ['a nonzero observed timeout', p => { p.resource_changes[0].change.before.timeout_milliseconds = 1000; }],
  ['a changed integration URI alongside the timeout', p => { p.resource_changes[0].change.after.uri = 'wrong'; }],
  ['removing real environment variables', p => { p.resource_changes[1].change.before.environment[0].variables = { KEY: 'value' }; }],
  ['adding real environment variables', p => { p.resource_changes[1].change.after.environment = [{ variables: { KEY: 'value' } }]; }],
  ['a different empty environment shape', p => { p.resource_changes[1].change.before.environment = [{ variables: {} }]; }],
  ['a changed Lambda bundle alongside the empty environment', p => { p.resource_changes[1].change.after.source_code_hash = 'wrong'; }],
  ['an unknown planned value', p => { p.resource_changes[1].change.after_unknown.last_modified = true; }],
  ['a replacement', p => { p.resource_changes[0].change.actions = ['delete', 'create']; }],
  ['a deletion', p => { p.resource_changes[0].change.actions = ['delete']; }],
  ['a creation', p => { p.resource_changes[0].change.actions = ['create']; }],
  ['a data resource', p => { p.resource_changes[0].mode = 'data'; }],
  ['an unlisted route', p => { p.resource_changes[0].address = 'module.subject_v1.aws_api_gateway_integration.routes["DELETE /"]'; }],
  ['a different resource address', p => { p.resource_changes[0].address = 'module.other.aws_api_gateway_integration.routes["GET /"]'; }],
  ['an API redeployment', p => { p.resource_changes.push({ ...integration(), address: 'module.subject_v1.aws_api_gateway_deployment.this[0]', type: 'aws_api_gateway_deployment' }); }],
  ['an output change', p => { p.output_changes.api_id = { actions: ['update'], before: 'old', after: 'new' }; }],
  ['a failed plan', p => { p.errored = true; }],
  ['an incomplete plan', p => { p.complete = false; }],
  ['an unsupported plan format', p => { p.format_version = '2.0'; }],
  ['missing resource changes', p => { delete p.resource_changes; }],
]) {
  test(`rejects ${name}`, () => {
    const value = plan([integration(), lambda()]);
    mutate(value);
    const result = run(value);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /Unexpected|Invalid/);
  });
}
