export async function handler() {
  await new Promise((resolve) => setTimeout(resolve, 5_000));

  return {
    statusCode: 200,
    body: "handler completed instead of timing out",
  };
}
