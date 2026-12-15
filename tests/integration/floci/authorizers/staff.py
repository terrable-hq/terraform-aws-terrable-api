from staff_token import allowed


def authorize(event, context):
    authorized = allowed(event.get("headers") or {})
    if event.get("version") == "2.0":
        return {"isAuthorized": authorized, "context": {"checked": "yes"}}

    return {
        "principalId": "fixture-user",
        "policyDocument": {
            "Version": "2012-10-17",
            "Statement": [{
                "Action": "execute-api:Invoke",
                "Effect": "Allow" if authorized else "Deny",
                "Resource": event["methodArn"],
            }],
        },
        "context": {"checked": "yes"},
    }
