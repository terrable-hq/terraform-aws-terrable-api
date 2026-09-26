import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
for (const fixture of ['authorizers', 'rest_paths']) {
  const checker = resolve(`tests/integration/floci/${fixture}/check-plan.mjs`);
  const known = {
    address: 'module.subject.aws_api_gateway_integration.routes["GET /"]',
    change: {
      actions: ['update'],
      before: { timeout_milliseconds: 0, uri: 'original-function', http_method: 'GET' },
      after: { timeout_milliseconds: 29000, uri: 'original-function', http_method: 'GET' },
    },
  };
  function check(changes) {
    const dir = mkdtempSync(join(tmpdir(), 'authorizer-plan-'));
    try {
      const file = join(dir, 'plan.json');
      writeFileSync(file, JSON.stringify({ resource_changes: changes }));
      return spawnSync(process.execPath, [checker, file], { encoding: 'utf8' }).status;
    } finally { rmSync(dir, { recursive: true }); }
  }
  test(`${fixture}: accepts no changes or the exact pinned timeout read-back difference`, () => {
    assert.equal(check([]), 0);
    assert.equal(check([known]), 0);
  });
  test(`${fixture}: never exempts a changed Lambda integration target`, () => {
    const change = structuredClone(known);
    change.change.after.uri = 'different-function';
    assert.notEqual(check([change]), 0);
  });
  test(`${fixture}: never exempts authorization, scope or resource lifecycle changes`, () => {
    for (const after of [{ authorization_type: 'NONE' }, { authorization_scopes: [] }]) {
      assert.notEqual(check([known, { address: 'module.subject.aws_apigatewayv2_route.routes["GET /"]', change: { actions: ['update'], before: {}, after } }]), 0);
    }
    const replacement = structuredClone(known);
    replacement.change.actions = ['delete', 'create'];
    assert.notEqual(check([replacement]), 0);
  });
}
