#!/usr/bin/env python3
"""login.py COMMAND...: logs tester in through greetd with the password, like the real login screen, and starts COMMAND."""
import json, os, socket, struct, sys

greetd = socket.socket(socket.AF_UNIX)
greetd.connect(os.environ["GREETD_SOCK"])


def ask(**message):
    data = json.dumps(message).encode()
    greetd.sendall(struct.pack("=I", len(data)) + data)
    size, = struct.unpack("=I", greetd.recv(4, socket.MSG_WAITALL))
    reply = json.loads(greetd.recv(size, socket.MSG_WAITALL))
    if reply["type"] == "error":
        sys.exit(f"Login failed: {reply}")
    return reply


reply = ask(type="create_session", username="tester")
while reply["type"] == "auth_message":
    secret = reply["auth_message_type"] == "secret"
    reply = ask(type="post_auth_message_response", response="ci-password" if secret else None)
ask(type="start_session", cmd=sys.argv[1:], env=[])
