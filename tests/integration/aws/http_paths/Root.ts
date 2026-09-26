type Event = {
  requestContext: { http: { method: string } };
  body?: string | null;
};

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "text/plain" },
    body: `routing-root:${event.requestContext.http.method}:${event.body ?? ""}`,
  };
}
