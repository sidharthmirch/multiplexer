"""Loopback fault proxy for SendQueueRecoveryTests and ChatMarksSaveTests. Prints its port on startup.
A fault is an HTTP status, -1 (the connection closes), -2 (the server takes the request, its answer is lost),
-3 (no answer while the fault lasts, then the connection closes) or -4 (the connection closes, and the
server takes the request only at /fixture/land)."""
from contextlib import suppress
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from threading import Lock
from time import monotonic, sleep

RETRY_AFTER_MS = 4000
MARKS = "/account_data/com.ramimaalouf.multiplexer.chats"
lock = Lock()
status = 0
target = ""
rejected = 0
last_refusal = None
first_recovery = None
held = []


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
                landing = held[:] if command == "land" else []
                if command == "pass":
                    status = 0
                elif command == "land":
                    held.clear()
                elif command != "stats":
                    kind, code = command.split("/")
                    status, target = int(code), kind
                    rejected, last_refusal, first_recovery = 0, None, None
                answer = {"rejected": rejected}
                if first_recovery is not None:
                    answer["recoveryMs"] = int(1000 * (first_recovery - last_refusal))
            for request in landing:
                self.forward(*request)
            self.fixture(answer)
            return

        is_target = (target == "all"
                     or (target == "event" and self.command == "PUT" and "/send/" in self.path)
                     or (target == "upload" and self.command == "POST" and "/upload" in self.path)
                     or (target == "marks" and self.command == "PUT" and self.path.endswith(MARKS)))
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
            while fault == -3 and status == -3:
                sleep(0.1)
            if fault == -2:
                self.forward(body)
            if fault == -4:
                with lock:
                    held.append((body, self.command, self.path, self.headers))
            if fault < 0:
                self.close_connection = True
                return
            if fault:
                kind = "M_FORBIDDEN" if fault == 403 else "M_UNKNOWN"
                self.fixture({"errcode": kind, "error": "Synthetic send failure"}, fault)
                return

        response, data = self.forward(body)
        if self.command == "POST" and self.path.endswith("/login") and response.status == 200:
            login = json.loads(data)
            login.pop("well_known", None)  # Keep the SDK on the proxy after login.
            data = json.dumps(login).encode()
        self.respond(response.status, data, response.getheaders())

    def forward(self, body, command=None, path=None, given=None):
        backend = HTTPConnection("127.0.0.1", 8008, timeout=65)
        try:
            headers = {key: value for key, value in (given or self.headers).items()
                       if key.lower() not in {"host", "connection"}}
            backend.request(command or self.command, path or self.path, body or None, headers)
            response = backend.getresponse()
            return response, response.read()
        finally:
            backend.close()

    do_GET = do_POST = do_PUT = do_DELETE = handle_request


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Proxy) as proxy:
        print(proxy.server_port, flush=True)
        proxy.serve_forever()
