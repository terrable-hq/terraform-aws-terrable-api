import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';

const checker = resolve('tests/integration/floci/rest_paths/check-plan.mjs');
const headers = {
  'method.response.header.Access-Control-Allow-Credentials': "'true'",
  'method.response.header.Access-Control-Allow-Headers': "'content-type,x-request-id'",
  'method.response.header.Access-Control-Allow-Methods': "'GET,POST,PATCH,DELETE,OPTIONS'",
  'method.response.header.Access-Control-Allow-Origin': "'https://app.example'",
  'method.response.header.Access-Control-Expose-Headers': "'x-request-id'",
  'method.response.header.Access-Control-Max-Age': "'7200'",
};
const declarations = Object.fromEntries(Object.keys(headers).map((key) => [key, true]));
const template = { 'application/json': '{"statusCode":200}' };

// Reduced from the 42 updates in the actual Floci 1.7.0 refreshed REST routing
// plan captured on 26/09/2026. IDs are placeholders; omitted fields were stable.
// The observed omissions are empty objects and empty strings, never null.
function observed(type, nested = false) {
  const identity = { rest_api_id: 'rest-api', resource_id: 'resource', http_method: 'OPTIONS' };
  const resourceName = nested ? 'nested_cors_preflight["/threads/{}"]' : 'cors_preflight[0]';
  let before;
  let after;
  if (type === 'aws_api_gateway_integration') {
    before = {
      ...identity, type: 'MOCK', uri: '', passthrough_behavior: 'NEVER',
      timeout_milliseconds: 0, request_templates: {}, content_handling: '',
    };
    after = { ...before, timeout_milliseconds: 29000, request_templates: template, content_handling: 'CONVERT_TO_TEXT' };
  } else if (type === 'aws_api_gateway_integration_response') {
    before = { ...identity, status_code: '200', response_templates: {}, selection_pattern: '', response_parameters: {}, content_handling: '' };
    after = { ...before, response_parameters: headers, content_handling: 'CONVERT_TO_TEXT' };
  } else {
    before = { ...identity, status_code: '200', response_models: {}, response_parameters: {} };
    after = { ...before, response_parameters: declarations };
  }
  return structuredClone({ address: `module.subject.${type}.${resourceName}`, type, change: { actions: ['update'], before, after } });
}

function check(changes) {
  const dir = mkdtempSync(join(tmpdir(), 'rest-path-plan-'));
  try {
    const file = join(dir, 'plan.json');
    writeFileSync(file, JSON.stringify({ resource_changes: changes }));
    return spawnSync(process.execPath, [checker, file], { encoding: 'utf8' });
  } finally {
    rmSync(dir, { recursive: true });
  }
}

const corsTypes = ['aws_api_gateway_integration', 'aws_api_gateway_integration_response', 'aws_api_gateway_method_response'];

for (const type of corsTypes) {
  test(`REST guard accepts only observed root/nested ${type} omissions`, () => {
    const result = check([observed(type), observed(type, true)]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /KNOWN EMULATOR GAP/);
  });
}

test('REST guard rejects incorrect or incomplete CORS response values and declarations', () => {
  for (const type of corsTypes.slice(1)) {
    for (const key of Object.keys(headers)) {
      const missing = observed(type);
      delete missing.change.after.response_parameters[key];
      assert.notEqual(check([missing]).status, 0, `${type}: missing ${key}`);
      const incorrect = observed(type);
      incorrect.change.after.response_parameters[key] = type === 'aws_api_gateway_method_response' ? false : "'unexpected'";
      assert.notEqual(check([incorrect]).status, 0, `${type}: incorrect ${key}`);
    }
    const extra = observed(type);
    extra.change.after.response_parameters['method.response.header.X-Unexpected'] = type === 'aws_api_gateway_method_response' ? true : "'extra'";
    assert.notEqual(check([extra]).status, 0, `${type}: extra header`);
  }
});

test('REST guard rejects altered or additional mock request templates and content handling', () => {
  for (const requestTemplates of [
    {},
    { 'application/json': '{"statusCode":204}' },
    { 'text/plain': '{"statusCode":200}' },
    { ...template, 'text/plain': '{"statusCode":200}' },
  ]) {
    const resource = observed('aws_api_gateway_integration');
    resource.change.after.request_templates = requestTemplates;
    assert.notEqual(check([resource]).status, 0, JSON.stringify(requestTemplates));
  }
  for (const type of corsTypes.slice(0, 2)) {
    const resource = observed(type);
    resource.change.after.content_handling = 'CONVERT_TO_BINARY';
    assert.notEqual(check([resource]).status, 0, `${type}: changed content handling`);
  }
});

test('REST guard does not treat partial or changed remote values as read-back omissions', () => {
  for (const type of corsTypes) {
    const resource = observed(type);
    const field = type === 'aws_api_gateway_integration' ? 'request_templates' : 'response_parameters';
    const firstKey = Object.keys(resource.change.after[field])[0];
    resource.change.before[field] = { [firstKey]: resource.change.after[field][firstKey] };
    assert.notEqual(check([resource]).status, 0, `${type}: nonempty remote ${field}`);
  }
  for (const type of corsTypes.slice(0, 2)) {
    const resource = observed(type);
    resource.change.before.content_handling = 'CONVERT_TO_BINARY';
    assert.notEqual(check([resource]).status, 0, `${type}: existing content handling differs`);
  }
});

test('REST CORS omissions are not exempted on unrelated resources or modules', () => {
  for (const type of corsTypes) {
    for (const address of [
      `module.subject.${type}.routes["OPTIONS /threads/{}"]`,
      `module.subject.${type}.other[0]`,
      `module.other.${type}.cors_preflight[0]`,
    ]) {
      const resource = observed(type);
      resource.address = address;
      assert.notEqual(check([resource]).status, 0, address);
    }
  }
});

test('REST guard never masks target, method, resource identity, authorization or lifecycle changes', () => {
  for (const type of corsTypes) {
    for (const [field, value] of [
      ['resource_id', 'different-resource'],
      ['rest_api_id', 'different-api'],
      ['http_method', 'GET'],
      ['authorization', 'NONE'],
      ['authorization_scopes', []],
    ]) {
      const resource = observed(type);
      resource.change.after[field] = value;
      assert.notEqual(check([resource]).status, 0, `${type}: ${field}`);
    }
    for (const actions of [['create'], ['delete'], ['delete', 'create'], ['create', 'delete']]) {
      const resource = observed(type);
      resource.change.actions = actions;
      assert.notEqual(check([resource]).status, 0, `${type}: ${actions}`);
    }
  }
  const resource = observed('aws_api_gateway_integration');
  resource.change.after.uri = 'different-function';
  assert.notEqual(check([resource]).status, 0, 'changed integration target');
});
