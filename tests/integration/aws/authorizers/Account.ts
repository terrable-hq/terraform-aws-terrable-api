export async function handler(event) {
  const auth = event.requestContext?.authorizer;
  return { statusCode: 200, body: JSON.stringify({ reached: "handler", nonce: auth?.lambda?.nonce ?? auth?.nonce }) };
}
