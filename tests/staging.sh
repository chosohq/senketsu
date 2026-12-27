#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
staging=$PWD/deploy/operations/staging
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"

issue() {
    local leaf=$1 ca=$2 usage=$3 name=$4 days=${5-30}
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=$name" -keyout "$leaf.key" -out "$leaf.csr"
    openssl x509 -req -in "$leaf.csr" -days "$days" -CA "$ca.crt" -CAkey "$ca.key" -CAcreateserial \
        -extfile <(printf 'basicConstraints=critical,CA:FALSE\nextendedKeyUsage=%s\nsubjectAltName=DNS:%s\n' "$usage" "$name") \
        -out "$leaf.crt"
}
for ca in server-ca callers; do
    openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 60 \
        -subj "/CN=$ca" -keyout "$ca.key" -out "$ca.crt" \
        -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign'
done
issue ingress server-ca serverAuth localhost
issue wrong server-ca serverAuth wrong.test
issue soon server-ca serverAuth localhost 1
issue client callers clientAuth fixture
issue short callers clientAuth fixture 1

python3 -I - "$staging" <<'PY'
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import threading

profile = Path.cwd() / "profile"
profile.mkdir()
marker = "sensitive-fixture-value"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def handle(self):
        if self.connection.getpeercert():
            super().handle()
        elif self.server.mode == "anonymous":
            self.connection.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")

    def respond(self, status, body=marker.encode()):
        self.send_response(status)
        self.send_header("X-Confidential", marker)
        self.send_header("Location", self.server.origin + "/redirect")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        s = self.server
        s.paths.append(self.path)
        if self.path == "/readyz":
            self.respond(302 if s.mode == "redirect" else 200, b"ready\n")
        elif self.path == "/dev/catalog":
            self.respond(200 if s.mode == "dev" else 404)
        elif self.path == "/reports":
            self.respond(200 if s.mode == "reports" else 401)
        elif self.path == "/orders/81":
            self.respond(200, s.order)
        elif self.path == "/receipts/81":
            reads = s.paths.count(self.path)
            if reads == 1:
                self.respond(404)
            elif reads > 2 and s.mode == "changed":
                self.respond(200, b'{"id":81}')
            else:
                self.respond(200, s.order)
        else:
            self.respond(500)

    def do_POST(self):
        s = self.server
        s.paths.append(self.path)
        assert self.path == "/orders" and self.headers["Host"] == s.origin[8:]
        assert self.connection.getpeercert() and "Authorization" not in self.headers
        purchase = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert purchase["shopper"].startswith("smoke-")
        assert purchase["total"] == 4100 and purchase["currency"] == "IDR"
        s.order = json.dumps(dict(purchase, id=81, status="placed")).encode()
        if s.mode == "ambiguous":
            self.respond(503)
        elif s.mode == "bad-order":
            self.respond(201, b'{"id":42,' + s.order[1:])
        else:
            self.respond(201, s.order)


@contextmanager
def fixture(mode="ok", leaf="ingress"):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(leaf + ".crt", leaf + ".key")
    ctx.load_verify_locations("callers.crt")
    ctx.verify_mode = ssl.CERT_OPTIONAL if mode in ("anonymous", "drop") else ssl.CERT_REQUIRED
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.origin = f"https://localhost:{server.server_port}"
        server.mode, server.paths, server.hellos = mode, [], []
        ctx.set_servername_callback(lambda conn, name, context: server.hellos.append(name))
        server.socket = ctx.wrap_socket(server.socket, server_side=True)
        thread = threading.Thread(target=server.serve_forever, args=(0.05,))
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join()


def check(server, target="aws", *, ok=False, armed=True, origin=None, approved=None, approved_origin=None,
          client="client", server_ca="server-ca", callers="callers", pin=None, private=True):
    origin = origin or server.origin
    for src, dest in [(client + ".crt", "caller.crt"), (client + ".key", "caller.key"),
                      (callers + ".crt", "callers.crt"), (server_ca + ".crt", "server-ca.crt")]:
        shutil.copyfile(src, profile / dest)
    (profile / "caller.key").chmod(0o600 if private else 0o640)
    der = ssl.PEM_cert_to_DER_cert((profile / "caller.crt").read_text())
    (profile / "approval.json").write_text(json.dumps({
        "target": approved or target, "origin": approved_origin or origin, "caller_sha256": pin or sha256(der).hexdigest(),
    }))
    command = [sys.argv[1], "--authorize-write" if armed else "--plan", target, origin, profile]
    env = dict(os.environ, SSLKEYLOGFILE=str(profile / "log"), HTTPS_PROXY="http://127.0.0.1:1")
    result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=12)
    output = result.stdout + result.stderr
    assert not (profile / "log").exists()
    assert all(word not in output for word in (marker, "smoke-", "PRIVATE KEY", "X-Confidential", "Traceback"))
    assert (result.returncode == 0) == ok, (server.mode, target, result.returncode, server.paths)
    assert "/redirect" not in server.paths


with fixture() as server:
    check(server, armed=False)
    check(server, target="other")
    check(server, approved="self-hosted")
    check(server, approved_origin="https://localhost")
    check(server, origin=server.origin.replace("https:", "http:"))
    check(server, origin=server.origin + "/")
    check(server, origin=server.origin.replace("localhost", "localhost@127.0.0.1"))
    check(server, origin=server.origin.replace("localhost", "127.0.0.1"))
    check(server, client="short")
    check(server, callers="server-ca")
    check(server, pin="0" * 64)
    check(server, private=False)
    assert not server.hellos
    check(server, server_ca="callers")
    assert server.hellos and not server.paths
for target in ("self-hosted", "aws", "gcp"):
    with fixture() as server:
        check(server, target, ok=True)
        assert server.paths == ["/readyz", "/dev/catalog"] + ([] if target == "self-hosted" else ["/reports"]) + [
            "/orders", "/orders/81", "/receipts/81", "/receipts/81", "/orders/81", "/receipts/81"]
for name in ("wrong", "soon"):
    with fixture(leaf=name) as server:
        check(server)
        assert not server.paths
for mode in ("anonymous", "drop", "redirect", "dev", "reports", "ambiguous", "bad-order", "changed"):
    with fixture(mode) as server:
        check(server)
        assert server.paths.count("/orders") == int(mode in ("ambiguous", "bad-order", "changed"))
print("Staging fixture: three targets, mTLS, authorization, trust, expiry, retry and failure checks passed")
PY
