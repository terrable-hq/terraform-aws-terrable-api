type Event = {
  routeKey: string;
  rawPath: string;
  requestContext: { http: { method: string } };
  pathParameters?: Record<string, string>;
  queryStringParameters?: Record<string, string>;
  body?: string | null;
};

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      handler: process.env.ROUTE_HANDLER,
      routeKey: event.routeKey,
      rawPath: event.rawPath,
      method: event.requestContext.http.method,
      pathParameters: event.pathParameters ?? {},
      parameterCount: Object.keys(event.pathParameters ?? {}).length,
      queryStringParameters: event.queryStringParameters ?? {},
      body: event.body ?? "",
    }),
  };
}
