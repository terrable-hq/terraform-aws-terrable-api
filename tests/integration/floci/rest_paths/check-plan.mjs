import { readFileSync } from "node:fs";
import { isDeepStrictEqual } from "node:util";

const plan = JSON.parse(readFileSync(process.argv[2], "utf8"));
const changes = (plan.resource_changes ?? []).filter((resource) => !["no-op", "read"].includes(resource.change.actions.join(",")));
// Exact omissions observed from Floci 1.7.0, limited to this fixture's CORS
// resources and configured values. Any other changed field still fails.
const headers = {
  "method.response.header.Access-Control-Allow-Headers": "'content-type,x-request-id'",
  "method.response.header.Access-Control-Allow-Methods": "'GET,POST,PATCH,DELETE,OPTIONS'",
  "method.response.header.Access-Control-Allow-Origin": "'https://app.example'",
  "method.response.header.Access-Control-Max-Age": "'7200'",
  "method.response.header.Access-Control-Allow-Credentials": "'true'",
  "method.response.header.Access-Control-Expose-Headers": "'x-request-id'",
};
const declarations = Object.fromEntries(Object.keys(headers).map((key) => [key, true]));
const corsAddress = /^module\.subject\.aws_api_gateway_(integration|integration_response|method_response)\.(?:cors_preflight\[0\]|nested_cors_preflight\["[^"\r\n]+"\])$/;

for (const resource of changes) {
  const { before, after, actions } = resource.change;
  let expected;
  if (/^module\.subject\.aws_api_gateway_integration\.routes\["[^"\r\n]+"\]$/.test(resource.address) &&
      before?.timeout_milliseconds === 0) {
    expected = { ...before, timeout_milliseconds: 29000 };
  }
  const corsType = resource.address.match(corsAddress)?.[1];
  if (before?.http_method === "OPTIONS") {
    if (corsType === "integration" && before.type === "MOCK" &&
        before.timeout_milliseconds === 0 && before.content_handling === "" &&
        isDeepStrictEqual(before.request_templates, {})) {
      expected = { ...before, timeout_milliseconds: 29000, content_handling: "CONVERT_TO_TEXT",
        request_templates: { "application/json": '{"statusCode":200}' } };
    } else if (corsType === "integration_response" && before.status_code === "200" &&
        before.content_handling === "" && isDeepStrictEqual(before.response_parameters, {})) {
      expected = { ...before, content_handling: "CONVERT_TO_TEXT", response_parameters: headers };
    } else if (corsType === "method_response" && before.status_code === "200" &&
        isDeepStrictEqual(before.response_parameters, {})) {
      expected = { ...before, response_parameters: declarations };
    }
  }
  if (actions.join(",") !== "update" || expected === undefined || !isDeepStrictEqual(expected, after)) {
    throw new Error(`Unexpected Floci drift: ${resource.address}`);
  }
}
console.log(changes.length
  ? `KNOWN EMULATOR GAP: ${changes.length} exact REST integration timeout/CORS read-back omissions; no other drift. Strict no-drift acceptance remains on AWS.`
  : "PASS: no drift");
