"""Two loopback TLS routes to one disposable Matrix homeserver for NET-01 checks."""

import argparse
import http.client
import json
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit


class Route(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    hop_headers = {"connection", "keep-alive", "transfer-encoding", "content-length", "upgrade"}

    def log_message(self, format, *args):
        # Request targets may contain query credentials. Log fixed test checkpoints only.
        pass

    def reply(self, status, body=b"", headers=()):
        self.send_response(status)
        for key, value in headers:
            if key.lower() not in self.hop_headers:
                self.send_header(key, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def json(self, status, document):
        self.reply(status, json.dumps(document).encode(), [("Content-Type", "application/json")])

    def handle_matrix(self):
        options = self.server.options
        control = json.loads(options.control.read_text(encoding="utf-8")) if options.control.exists() else {}
        candidate = self.server.is_candidate
        path = urlsplit(self.path).path
        auth = self.headers.get("Authorization") is not None
        if path == "/.well-known/matrix/client":
            print(f"well-known authorization={auth}", flush=True)
            time.sleep(control.get("discovery_delay", 0))
            if control.get("discovery_redirect"):
                return self.reply(302, headers=[("Location", f"https://127.0.0.1:{options.new_port}/redirect-trap")])
            port = options.new_port if control.get("moved") else options.old_port
            return self.json(200, {"m.homeserver": {"base_url": f"https://localhost:{port}"}})
        if path == "/redirect-trap":
            print(f"REDIRECT TRAP authorization={auth}", flush=True)
            return self.reply(404)
        mode = control.get("candidate", "normal") if candidate else control.get("old", "normal")
        if mode == "offline":
            self.close_connection = True
            return
        whoami = path == "/_matrix/client/v3/account/whoami"
        if whoami:
            print(f"{'new' if candidate else 'old'} whoami authorization={auth}", flush=True)
            if mode == "redirect":
                return self.reply(307, headers=[("Location", f"https://127.0.0.1:{options.old_port}/redirect-trap")])

        upstream = http.client.HTTPConnection("127.0.0.1", options.upstream_port, timeout=55)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            headers = {key: value for key, value in self.headers.items() if key.lower() not in self.hop_headers}
            upstream.request(self.command, self.path, body=self.rfile.read(length) if length else None, headers=headers)
            response = upstream.getresponse()
            body = response.read()
            if whoami and response.status == 200 and mode in ("wrong-user", "wrong-device"):
                identity = json.loads(body)
                key = "user_id" if mode == "wrong-user" else "device_id"
                identity[key] += "-different"
                return self.json(200, identity)
            if self.command == "PUT" and "/send/" in path:
                time.sleep(control.get("send_delay", 0))
                print(f"{'new' if candidate else 'old'} send status={response.status}", flush=True)
            self.reply(response.status, body, response.getheaders())
        except (OSError, http.client.HTTPException):
            self.reply(502)
        finally:
            upstream.close()

    do_GET = do_POST = do_PUT = do_DELETE = handle_matrix


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream-port", required=True, type=int)
    parser.add_argument("--old-port", type=int, default=9443)
    parser.add_argument("--new-port", type=int, default=9444)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    parser.add_argument("--candidate-cert")
    parser.add_argument("--candidate-key")
    parser.add_argument("--control", required=True, type=Path)
    options = parser.parse_args()
    if bool(options.candidate_cert) != bool(options.candidate_key):
        parser.error("supply both --candidate-cert and --candidate-key")
    with ThreadingHTTPServer(("127.0.0.1", options.old_port), Route) as old, \
            ThreadingHTTPServer(("127.0.0.1", options.new_port), Route) as new:
        for server, candidate in [(old, False), (new, True)]:
            server.is_candidate = candidate
            server.options = options
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            cert = options.candidate_cert if candidate and options.candidate_cert else options.cert
            key = options.candidate_key if candidate and options.candidate_key else options.key
            tls.load_cert_chain(cert, key)
            server.socket = tls.wrap_socket(server.socket, server_side=True)
        thread = threading.Thread(target=old.serve_forever, daemon=True)
        thread.start()
        print(f"NET-01 fixture listening on localhost:{options.old_port} and localhost:{options.new_port}", flush=True)
        try:
            new.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            old.shutdown()
            thread.join()


if __name__ == "__main__":
    main()
