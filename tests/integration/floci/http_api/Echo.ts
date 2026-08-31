import { message } from "./message";

type Event = {
  httpMethod?: string;
  requestContext?: { http?: { method?: string } };
  body: string | null;
};

export async function handler(event: Event) {
  // Test-only compatibility: Floci 1.7.0 always sends HTTP API payload 2.0,
  // even with 1.0 configured. AWS CLI checks the integration's 1.0 setting;
  // real AWS coverage is still needed to verify the actual event shape.
  const method = event.httpMethod ?? event.requestContext?.http?.method;
  return {
    statusCode: 200,
    headers: { "content-type": "text/plain" },
    body: `${message}:${method}:${event.body ?? ""}`,
  };
}
