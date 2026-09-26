import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

// All inputs below are independent AWS CLI observations of the deployed API,
// integrations and Lambda resource policies, never Terraform state assertions.
const [directory, apiId, apiName = "terrable-floci-test", region = "us-east-1", account = ""] = process.argv.slice(2);
const read = (name) => JSON.parse(readFileSync(`${directory}/${name}.json`, "utf8"));
const routes = read("routing-routes").Items;
const integrations = read("routing-integrations").Items;
const expected = new Map([
  ["GET /", ["TestHandler", "GET/"]],
  ["POST /", ["TestHandler", "POST/"]],
  ["PUT /", ["TestHandler", "PUT/"]],
  ["GET /threads", ["Threads", "GET/threads"]],
  ["POST /threads", ["Threads", "POST/threads"]],
  ["GET /threads/{id}", ["Thread", "GET/threads/*"]],
  ["GET /threads/{id}/messages/{messageId}", ["Message", "GET/threads/*/messages/*"]],
  ["GET /threads/latest", ["Latest", "GET/threads/latest"]],
  ["GET /files/{proxy+}", ["Files", "GET/files/*"]],
  ["ANY /echo/{id}", ["Any", "*/echo/*"]],
  ["GET /echo/{id}", ["Explicit", "GET/echo/*"]],
]);

assert.deepEqual(routes.map((route) => route.RouteKey).sort(), [...expected.keys()].sort(), "exact route keys");
const statements = new Map();
for (const [routeKey, [handler, permissionPath]] of expected) {
  const route = routes.find((candidate) => candidate.RouteKey === routeKey);
  const integration = integrations.find((candidate) => `integrations/${candidate.IntegrationId}` === route.Target);
  assert.ok(integration, `${routeKey}: target integration exists`);
  assert.equal(integration.IntegrationType, "AWS_PROXY", routeKey);
  assert.equal(integration.PayloadFormatVersion, "2.0", routeKey);
  assert.ok(integration.IntegrationUri.includes(`:function:${apiName}-${handler}/invocations`), `${routeKey}: correct Lambda target`);
  if (!statements.has(handler)) statements.set(handler, []);
  statements.get(handler).push(permissionPath);
}

for (const [handler, permissionPaths] of statements) {
  const policy = read(`routing-policy-${handler}`);
  const observedPaths = policy.Statement.map((statement) => {
    assert.equal(statement.Effect, "Allow", `${handler}: effect`);
    assert.equal(statement.Action, "lambda:InvokeFunction", `${handler}: action`);
    assert.equal(statement.Principal.Service, "apigateway.amazonaws.com", `${handler}: principal`);
    const source = statement.Condition.ArnLike["AWS:SourceArn"];
    // Floci sets skip_requesting_account_id and therefore defaults to an empty
    // account. The optional AWS runner passes its independently queried STS
    // account. Require the exact prefix in either environment, never wildcards.
    const prefix = `arn:aws:execute-api:${region}:${account}:${apiId}/$default/`;
    assert.ok(source.startsWith(prefix), `${handler}: invoke permission restricts the region, API and default stage`);
    return source.slice(prefix.length);
  });
  assert.deepEqual(observedPaths.sort(), permissionPaths.sort(), `${handler}: exact method/path permissions`);
}
console.log("PASS: independently inspected all HTTP route targets and exact method/path Lambda permissions.");
