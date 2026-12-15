from message import PREFIX


def handler(event, context):
    method = event["requestContext"]["http"]["method"]
    return {
        "statusCode": 200,
        "headers": {"content-type": "text/plain"},
        "body": f"{PREFIX}:{method}:{event.get('body') or ''}",
    }
