"""Read an existing health snapshot from an unprivileged WSGI worker."""

import hmac
import os
import re
from pathlib import Path


def create_app(snapshot, token_file):
    def serve(env, start_response):
        def respond(status, body=b""):
            headers = [
                ("Content-Type", "application/json"),
                ("Content-Length", str(len(body))),
                ("Cache-Control", "no-store"),
                ("X-Content-Type-Options", "nosniff"),
            ]
            if status.startswith("405"):
                headers.append(("Allow", "GET"))
            if status.startswith("401"):
                headers.append(("WWW-Authenticate", "Bearer"))
            start_response(status, headers)
            return [body]

        if env.get("PATH_INFO") != "/v1/health" or env.get("QUERY_STRING"):
            return respond("404 Not Found")
        if env.get("REQUEST_METHOD") != "GET":
            return respond("405 Method Not Allowed")
        try:
            token = token_file.read_bytes().strip()
            if not re.fullmatch(rb"[a-zA-Z0-9._~-]{32,512}", token):
                return respond("503 Service Unavailable")
            auth = env.get("HTTP_AUTHORIZATION", "").encode("latin1")
            if not hmac.compare_digest(auth, b"Bearer " + token):
                return respond("401 Unauthorized")
            with snapshot.open("rb") as stream:
                body = stream.read(256 * 1024 + 1)
            if not 0 < len(body) <= 256 * 1024:
                return respond("503 Service Unavailable")
            return respond("200 OK", body)
        except OSError:
            return respond("503 Service Unavailable")

    return serve


def application(env, start_response):
    app = create_app(Path(os.environ["HEALTH_SNAPSHOT"]), Path(os.environ["HEALTH_TOKEN_FILE"]))
    return app(env, start_response)
