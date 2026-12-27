import { message } from "./message";

type Event = {
  requestContext: { http: { method: string } };
  body: string | null;
};

export async function echo(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "text/plain" },
    body: `${message}:${event.requestContext.http.method}:${event.body ?? ""}`,
  };
}
