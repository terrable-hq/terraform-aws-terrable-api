export const handler = async (event: unknown) => {
  console.log(JSON.stringify({ received: event }));
  return event;
};
