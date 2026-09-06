type Event = { queryStringParameters?: { fast?: string } | null };

export async function handler(event: Event) {
  // Exercise the same deployed handler below and above its configured timeout.
  const delay = event.queryStringParameters?.fast === "true" ? 100 : 5_000;
  await new Promise((resolve) => setTimeout(resolve, delay));

  return {
    statusCode: 200,
    body: "handler completed",
  };
}
