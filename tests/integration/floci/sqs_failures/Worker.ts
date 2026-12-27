type SqsRecord = {
  body: string;
  messageId: string;
  attributes: { ApproximateReceiveCount: string };
};

export const handler = async ({ Records }: { Records: SqsRecord[] }) => {
  const batch = Records.map(record => ({
    id: record.messageId,
    body: record.body,
    receives: Number(record.attributes.ApproximateReceiveCount),
  }));
  console.log("BATCH " + JSON.stringify(batch));

  // Throwing fails the whole invocation. On redelivery both records succeed.
  if (batch.some(record => record.body === "throw" && record.receives === 1)) {
    throw new Error("Intentional first-attempt batch failure");
  }

  // Only this record should be retried and eventually dead-lettered.
  return {
    batchItemFailures: batch.filter(record => record.body === "poison")
      .map(record => ({ itemIdentifier: record.id })),
  };
};
