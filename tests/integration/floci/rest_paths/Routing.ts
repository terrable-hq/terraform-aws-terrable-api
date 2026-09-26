type Event = {
  resource: string;
  path: string;
  httpMethod: string;
  pathParameters?: Record<string, string>;
  queryStringParameters?: Record<string, string>;
  body?: string | null;
};

export async function handler(event: Event) {
  return {
    statusCode: 200,
    headers: {
      "content-type": "application/json",
      "access-control-allow-origin": "https://app.example",
      "access-control-allow-credentials": "true",
      "access-control-expose-headers": "x-request-id",
      "x-request-id": "rest-routing-test",
    },
    body: JSON.stringify({
      handler: process.env.ROUTE_HANDLER,
      resource: event.resource,
      path: event.path,
      method: event.httpMethod,
      pathParameters: event.pathParameters ?? {},
      parameterCount: Object.keys(event.pathParameters ?? {}).length,
      queryStringParameters: event.queryStringParameters ?? {},
      body: event.body ?? "",
    }),
  };
}
