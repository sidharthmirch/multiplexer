"""Loopback fault proxy for SendQueueRecoveryTests. Prints its port on startup."""
from contextlib import suppress
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from threading import Lock
from time import monotonic

RETRY_AFTER_MS = 4000
lock = Lock()
status = 0
target = ""
rejected = 0
last_refusal = None
first_recovery = None


class Proxy(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def respond(self, code, body, headers=()):
        with suppress(BrokenPipeError, ConnectionResetError):  # A cancelled long poll can close first.
            self.send_response(code)
            for name, value in headers:
                if name.lower() not in {"content-length", "transfer-encoding", "connection"}:
                    self.send_header(name, value)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    def fixture(self, value, code=200, headers=()):
        self.respond(code, json.dumps(value).encode(), (*headers, ("Content-Type", "application/json")))

    def handle_request(self):
        global status, target, rejected, last_refusal, first_recovery
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path.startswith("/.well-known/"):
            self.fixture({}, 404)
            return
        if self.path.startswith("/fixture/"):
            with lock:
                command = self.path.removeprefix("/fixture/")
                if command == "pass":
                    status = 0
                elif command != "stats":
                    kind, code = command.split("/")
                    status, target = int(code), kind
                    rejected, last_refusal, first_recovery = 0, None, None
                answer = {"rejected": rejected}
                if first_recovery is not None:
                    answer["recoveryMs"] = int(1000 * (first_recovery - last_refusal))
            self.fixture(answer)
            return

        is_target = (target == "all"
                     or (target == "event" and self.command == "PUT" and "/send/" in self.path)
                     or (target == "upload" and self.command == "POST" and "/upload" in self.path))
        if is_target:
            with lock:
                fault = status
                if fault:
                    rejected += 1
                    last_refusal = monotonic()
                elif last_refusal is not None and first_recovery is None:
                    first_recovery = monotonic()
            if fault == 429:
                self.fixture({"errcode": "M_LIMIT_EXCEEDED", "error": "Try again",
                              "retry_after_ms": RETRY_AFTER_MS}, 429,
                             (("Retry-After", str(RETRY_AFTER_MS // 1000)),))
                return
            if fault == -1:
                self.close_connection = True
                return
            if fault:
                kind = "M_FORBIDDEN" if fault == 403 else "M_UNKNOWN"
                self.fixture({"errcode": kind, "error": "Synthetic send failure"}, fault)
                return

        backend = HTTPConnection("127.0.0.1", 8008, timeout=65)
        try:
            headers = {key: value for key, value in self.headers.items()
                       if key.lower() not in {"host", "connection"}}
            backend.request(self.command, self.path, body or None, headers)
            response = backend.getresponse()
            data = response.read()
            if self.command == "POST" and self.path.endswith("/login") and response.status == 200:
                login = json.loads(data)
                login.pop("well_known", None)  # Keep the SDK on the proxy after login.
                data = json.dumps(login).encode()
            self.respond(response.status, data, response.getheaders())
        finally:
            backend.close()

    do_GET = do_POST = do_PUT = do_DELETE = handle_request


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Proxy) as proxy:
        print(proxy.server_port, flush=True)
        proxy.serve_forever()
