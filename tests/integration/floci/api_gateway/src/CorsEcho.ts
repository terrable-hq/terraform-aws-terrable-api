import { message } from "./message";

type Event = { httpMethod: string; body: string | null };

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: {
      "content-type": "text/plain",
      "access-control-allow-origin": "https://app.example",
      "access-control-allow-credentials": "true",
      "access-control-expose-headers": "x-request-id",
      "x-request-id": "terrable-cors-test",
    },
    body: `${message}:${event.httpMethod}:${event.body ?? ""}`,
  };
}
