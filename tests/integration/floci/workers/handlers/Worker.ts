import { message } from "./message";

type Record = {
  messageId: string;
  body: string;
  messageAttributes: { trace: { stringValue: string } };
};

export async function handler(event: { Records: Record[] } | { marker: string }) {
  if ("Records" in event) {
    for (const record of event.Records) {
      console.log(`QUEUE|${message}|${record.messageId}|${record.messageAttributes.trace.stringValue}|${record.body}`);
    }
  } else {
    console.log(`TIMER|${message}|${event.marker}`);
  }
  return { batchItemFailures: [] };
}
