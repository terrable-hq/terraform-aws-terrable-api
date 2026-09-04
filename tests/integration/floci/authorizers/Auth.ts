export async function handler(event) {
  const token = event.authorizationToken ?? event.headers?.authorization ?? event.headers?.Authorization;
  const allowed = token === (process.env.ALLOWED_TOKEN ?? "allow");
  if (event.version === "2.0" && process.env.POLICY_RESPONSE !== "true") {
    return { isAuthorized: allowed, context: { checked: "yes" } };
  }
  return {
    principalId: "fixture-user",
    policyDocument: {
      Version: "2012-10-17",
      Statement: [{ Action: "execute-api:Invoke", Effect: allowed ? "Allow" : "Deny", Resource: event.methodArn ?? event.routeArn }],
    },
    context: { checked: "yes" },
  };
}
