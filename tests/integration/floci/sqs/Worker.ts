type Event =
  | { requestContext: { http: { method: string } } }
  | { Records: { body: string }[] };

export const handler = async (event: Event) => {
  if ("requestContext" in event) {
    return { statusCode: 200, body: `worker:${event.requestContext.http.method}` };
  }
  for (const record of event.Records) console.log(`SQS_DELIVERED:${record.body}`);
  return { batchItemFailures: [] };
};
