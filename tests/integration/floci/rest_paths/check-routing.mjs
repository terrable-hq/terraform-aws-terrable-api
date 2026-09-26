import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";

const [mode, directory, phase, apiId, apiName = "terrable-floci-rest-paths", region = "us-east-1", account = ""] = process.argv.slice(2);
const read = (name) => JSON.parse(readFileSync(`${directory}/${name}.json`, "utf8"));
// Floci ignores UpdateResource; the native fixture/account exercises renames.
const renamed = phase === "updated" && account !== "";
const routes = [
  ["GET", "/", "Root", "GET/"],
  ["GET", "/threads", "Threads", "GET/threads"],
  ["POST", "/threads", "Threads", "POST/threads"],
  ["GET", "/threads/{id}", "Thread", "GET/threads/*"],
  ["GET", "/threads/{id}/messages/{messageId}", "Message", "GET/threads/*/messages/*"],
  ["GET", "/threads/latest", "Latest", "GET/threads/latest"],
  ["GET", "/files/{proxy+}", "Files", "GET/files/*"],
  ["ANY", "/echo/{id}", "Any", "*/echo/*"],
  ["GET", "/echo/{id}", "Explicit", "GET/echo/*"],
  ["DELETE", `/threads/{id}/${phase === "updated" ? "archive" : "obsolete"}`, "Mutable", `DELETE/threads/*/${phase === "updated" ? "archive" : "obsolete"}`],
  ["GET", `/rename/{${renamed ? "new" : "old"}}`, "Rename", "GET/rename/*"],
  ["POST", `/rename/{${renamed ? "new" : "old"}}/child`, "Rename", "POST/rename/*/child"],
];
const routedPaths = [...new Set(routes.map(([, path]) => path))];
const allPaths = new Set(["/"]);
for (const path of routedPaths) {
  const parts = path.split("/").filter(Boolean);
  for (let length = 1; length <= parts.length; length++) allPaths.add(`/${parts.slice(0, length).join("/")}`);
}
const resources = read(`${phase}-resources`).items;
assert.deepEqual(resources.map((resource) => resource.path).sort(), [...allPaths].sort(), "exact deployed REST resource tree");
const byPath = new Map(resources.map((resource) => [resource.path, resource]));
for (const resource of resources) {
  if (resource.path !== "/") {
    const slash = resource.path.lastIndexOf("/");
    assert.equal(resource.pathPart, resource.path.slice(slash + 1), `${resource.path}: path part`);
    assert.equal(resource.parentId, byPath.get(resource.path.slice(0, slash) || "/").id, `${resource.path}: shared parent`);
  }
  const methods = routes.filter(([, path]) => path === resource.path).map(([method]) => method);
  if (routedPaths.includes(resource.path)) methods.push("OPTIONS");
  // Floci 1.7.0 omits resourceMethods even with --embed methods. Each expected
  // binding is still queried independently through GetMethod below; real AWS
  // also checks the complete embedded inventory, including intermediate nodes.
  if (resource.resourceMethods !== undefined || account !== "") {
    assert.deepEqual(Object.keys(resource.resourceMethods ?? {}).sort(), methods.sort(), `${resource.path}: exact methods, including managed CORS only on routed paths`);
  }
}
if (phase === "updated") {
  for (const resource of read("initial-resources").items) {
    if (byPath.has(resource.path)) assert.equal(byPath.get(resource.path).id, resource.id, `${resource.path}: retained shared resource identity`);
    if (renamed && resource.path.startsWith("/rename/{old}")) {
      const renamedPath = resource.path.replace("/rename/{old}", "/rename/{new}");
      assert.equal(byPath.get(renamedPath).id, resource.id, `${renamedPath}: parameter rename retains resource and descendant identity`);
    }
  }
  assert.notEqual(read("updated-stage").deploymentId, read("initial-stage").deploymentId, "route edits publish a fresh REST deployment");
  if (!renamed) console.log("KNOWN EMULATOR GAP: Floci ignores UpdateResource patches; parameter/descendant rename checks run on native AWS. Removal/addition, retained parents and redeployment are checked here.");
}
const requests = [...routes, ...routedPaths.map((path) => ["OPTIONS", path])];
if (mode === "collect") {
  writeFileSync(`${directory}/request-checks.tsv`, requests.map(([method, path], index) => `${index}\t${method}\t${byPath.get(path).id}`).join("\n") + "\n");
  console.log(`PASS: independently inspected ${resources.length} REST resources and their parent relationships.`);
} else if (mode === "verify") {
  const responseParameters = {
    "method.response.header.Access-Control-Allow-Headers": "'content-type,x-request-id'",
    "method.response.header.Access-Control-Allow-Methods": "'GET,POST,PATCH,DELETE,OPTIONS'",
    "method.response.header.Access-Control-Allow-Origin": "'https://app.example'",
    "method.response.header.Access-Control-Max-Age": "'7200'",
    "method.response.header.Access-Control-Allow-Credentials": "'true'",
    "method.response.header.Access-Control-Expose-Headers": "'x-request-id'",
  };
  let omittedCorsMappings = 0;
  for (const [index, [method, path, handler]] of requests.entries()) {
    const observedMethod = read(`${phase}-method-${index}`);
    const integration = read(`${phase}-integration-${index}`);
    assert.equal(observedMethod.httpMethod, method, `${method} ${path}: method`);
    assert.equal(observedMethod.authorizationType, "NONE", `${method} ${path}: public binding`);
    if (handler) {
      assert.equal(integration.type, "AWS_PROXY", `${method} ${path}: Lambda proxy`);
      assert.equal(integration.httpMethod, "POST", `${method} ${path}: Lambda invocation method`);
      assert.ok(integration.uri.includes(`:function:${apiName}-${handler}/invocations`), `${method} ${path}: correct Lambda target`);
    } else {
      assert.equal(integration.type, "MOCK", `${path}: CORS mock`);
      // Query responses directly: Floci omits their embedded representations.
      const methodResponse = read(`${phase}-method-response-${index}`);
      const integrationResponse = read(`${phase}-integration-response-${index}`);
      assert.equal(methodResponse.statusCode, "200", `${path}: CORS method response`);
      assert.equal(integrationResponse.statusCode, "200", `${path}: CORS integration response`);
      if (account === "" && methodResponse.responseParameters === undefined && integrationResponse.responseParameters === undefined) {
        // Floci drops these configured mappings on read and on HTTP responses.
        // AWS mode and the dedicated native header probes require every value.
        omittedCorsMappings++;
      } else {
        assert.deepEqual(methodResponse.responseParameters,
          Object.fromEntries(Object.keys(responseParameters).map((key) => [key, true])), `${path}: CORS response declarations`);
        assert.deepEqual(integrationResponse.responseParameters, responseParameters, `${path}: exact CORS header mappings`);
      }
    }
  }
  for (const handler of new Set(routes.map(([, , handler]) => handler))) {
    const policy = read(`${phase}-policy-${handler}`);
    const prefix = `arn:aws:execute-api:${region}:${account}:${apiId}/default/`;
    const paths = policy.Statement.map((statement) => {
      assert.equal(statement.Effect, "Allow", handler);
      assert.equal(statement.Action, "lambda:InvokeFunction", handler);
      assert.equal(statement.Principal.Service, "apigateway.amazonaws.com", handler);
      const source = statement.Condition.ArnLike["AWS:SourceArn"];
      assert.ok(source.startsWith(prefix), `${handler}: exact region/account/API/stage prefix`);
      return source.slice(prefix.length);
    });
    assert.deepEqual(paths.sort(), routes.filter(([, , target]) => target === handler).map(([, , , path]) => path).sort(), `${handler}: exact method/path permissions`);
  }
  if (omittedCorsMappings) console.log(`KNOWN EMULATOR GAP: Floci omits CORS response header mappings for ${omittedCorsMappings} preflights; native AWS checks require exact mappings and HTTP headers.`);
  console.log("PASS: independently inspected REST route integrations, every CORS preflight, and exact Lambda invoke permissions.");
} else throw new Error(`Unknown mode: ${mode}`);
