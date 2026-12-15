import os


def allowed(headers):
    token = headers.get("authorization") or headers.get("Authorization")
    return token == os.environ["ALLOWED_TOKEN"]
