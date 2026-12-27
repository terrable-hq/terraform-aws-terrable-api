from message import PREFIX


def handler(event, context):
    if "Records" in event:
        if not event["Records"]:
            raise ValueError("empty SQS batch")
        for record in event["Records"]:
            trace = record["messageAttributes"]["trace"]["stringValue"]
            print("|".join(["QUEUE", PREFIX, record["messageId"], trace, record["body"]]))
    else:
        print("|".join(["TIMER", PREFIX, event["marker"]]))
    return {"batchItemFailures": []}
