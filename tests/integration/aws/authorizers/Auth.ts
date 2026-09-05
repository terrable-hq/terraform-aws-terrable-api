import { randomUUID } from "node:crypto";
export async function handler(event) {
  const token = event.authorizationToken ?? event.headers?.authorization ?? event.headers?.Authorization;
  const allowed = token === "allow" || token === "allow2";
  const context = { nonce: randomUUID() };
  if (event.version === "2.0" && process.env.POLICY_RESPONSE !== "true") {
    return { isAuthorized: allowed, context };
  }
  return { principalId: "fixture", context, policyDocument: { Version: "2012-10-17", Statement: [
    { Action: "execute-api:Invoke", Effect: allowed ? "Allow" : "Deny", Resource: event.methodArn ?? event.routeArn },
  ] } };
}
