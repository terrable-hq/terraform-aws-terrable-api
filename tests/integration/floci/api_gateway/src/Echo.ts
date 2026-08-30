import { message } from "./message";

type Event = { httpMethod: string; body: string | null };

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "text/plain" },
    body: `${message}:${event.httpMethod}:${event.body ?? ""}`,
  };
}
