import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
const config = JSON.parse(readFileSync("/state/outputs.json", "utf8")).verification.value;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
// Never print tokens, secrets, HTTP bodies or complete request errors.
async function token(clientName, scope) {
  const client = config.clients[clientName];
  for (let attempt = 0; attempt < 24; attempt++) {
    try {
      const response = await fetch(client.token_endpoint, {
        method: "POST", signal: AbortSignal.timeout(15000),
        headers: { Authorization: `Basic ${Buffer.from(`${client.id}:${client.secret}`).toString("base64")}`, "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "client_credentials", scope }),
      });
      if (response.ok) {
        const data = await response.json();
        if (data.access_token) return data.access_token;
      }
    } catch { /* Hosted domain/DNS propagation can lag provisioning. */ }
    await sleep(5000);
  }
  throw new Error(`Token issuance failed for fixture client ${clientName}`);
}
async function check(api, method, credential, expected, label) {
  for (let attempt = 0; attempt < 12; attempt++) {
    let response;
    try {
      response = await fetch(api.endpoint, { method, headers: credential ? { Authorization: credential } : {}, signal: AbortSignal.timeout(20000) });
    } catch {
      if (attempt < 11) { await sleep(2000); continue; }
      throw new Error(`${label}: network request failed`);
    }
    if (response.status !== expected && attempt < 11) { await sleep(2000); continue; }
    assert.equal(response.status, expected, `${label}: unexpected HTTP status`);
    console.log(`PASS: ${label} (${response.status})`);
    return method === "HEAD" || expected !== 200 ? null : response.json();
  }
}
try {
  const read = await token("web", "account/read");
  const write = await token("web", "account/write");
  const other = await token("other", "account/read");
  const foreign = await token("foreign", "account/read");
  const parts = read.split(".");
  parts[2] = (parts[2][0] === "A" ? "B" : "A") + parts[2].slice(1);
  for (const [version, api] of Object.entries(config.apis)) {
    await check(api, "GET", read, 200, `${version} valid Cognito token`);
    await check(api, "GET", null, 401, `${version} missing token`);
    await check(api, "GET", write, 403, `${version} insufficient scope`);
    await check(api, "GET", foreign, 401, `${version} wrong issuer`);
    await check(api, "GET", parts.join("."), 401, `${version} invalid signature`);
    if (version === "v2") await check(api, "GET", other, 401, "v2 wrong audience/client");
    await check(api, "HEAD", null, 200, `${version} explicit public HEAD`);
    await check(api, "DELETE", null, config.public_delete ? 200 : 401, `${version} authorization update`);
    for (const method of ["POST", "PUT", "PATCH"]) {
      await check(api, method, "allow", 200, `${version} ${method} Lambda allow`);
      await check(api, method, "deny", 403, `${version} ${method} Lambda deny`);
      await check(api, method, null, version === "v1" && method === "POST" ? 403 : 401, `${version} ${method} missing identity`);
    }
    const first = await check(api, "PATCH", "allow", 200, `${version} cached request one`);
    const second = await check(api, "PATCH", "allow", 200, `${version} cached request two`);
    const different = await check(api, "PATCH", "allow2", 200, `${version} different cache identity`);
    assert.ok(first.nonce, `${version}: authorizer context missing`);
    assert.equal(first.nonce, second.nonce, `${version}: cache did not reuse authorization`);
    assert.notEqual(first.nonce, different.nonce, `${version}: cache leaked between identities`);
    console.log(`PASS: ${version} cache reuse and identity isolation`);
  }
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
