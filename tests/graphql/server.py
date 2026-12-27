import base64
import collections
import hashlib
import json
import os
import socketserver
import ssl
import struct
import subprocess
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def encode(value):
    return json.dumps(value, separators=(",", ":")).encode()


def frame(op, body, final=True):
    size = len(body)
    length = bytes([size]) if size < 126 else b"\x7e" + struct.pack("!H", size)
    return bytes([(128 if final else 0) | op]) + length + body


errors = [
    {"message": "denied", "extensions": {"code": "PERMISSION_DENIED"},
     "path": ["update", 1], "locations": [{"line": 1, "column": 2}]},
    {"message": "later", "extensions": {"code": "INTERNAL"}},
]
protocol = "graphql-transport-ws"
done = collections.Counter()
failures = []


class Service(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 8

    def log_message(self, *args):
        pass

    def check_tls(self):
        assert isinstance(self.connection, ssl.SSLSocket)
        assert self.connection.selected_alpn_protocol() == "http/1.1"
        name = "api.test" if self.headers["Host"].startswith("api.test:") else None
        assert self.connection.fixture_name == name

    def start_case(self):
        self.close_connection = True
        if isinstance(self.connection, ssl.SSLSocket):
            self.check_tls()
        assert self.path == "/base/gql"
        assert self.headers["traceparent"].startswith("00-")
        assert self.headers["x-senketsu-meta-ctx-tenant"] == "InRlc3Qi"
        self.case = self.headers["x-case"]
        return self.case

    def reply(self, status, payload):
        data = encode(payload)
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        if self.case == "query":
            self.send_header("Set-Cookie", "a=one")
            self.send_header("Set-Cookie", "b=two")
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        if self.path == "/base/books":
            self.check_tls()
            assert self.headers["x-senketsu-meta-ctx-tenant"] == "InRlc3Qi"
            assert self.rfile.read(int(self.headers["Content-Length"])) == b"[]"
            self.server.pooled = self.request
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n[42]")
            done["openapi"] += 1
            return
        if self.path == "/base/pool":
            self.check_tls()
            assert self.request is self.server.pooled
            assert self.rfile.read(int(self.headers["Content-Length"])) == b"\x00\xff\x01"
            self.case = "pool"
            self.reply(200, 42)
            done["reuse"] += 1
            return
        if self.path.startswith("/base/upload/") or self.path == "/base/producer":
            self.check_tls()
            assert self.headers["Transfer-Encoding"] == "chunked" and "Content-Length" not in self.headers
            assert self.headers["x-senketsu-meta-ctx-tenant"] == "InRlc3Qi"
            if self.path == "/base/producer":
                assert not self.rfile.read(1)
                done["producer"] += 1
                return
            for chunk in (b"\xff" * 65536, b"end", b""):
                assert int(self.rfile.readline(), 16) == len(chunk)
                assert self.rfile.read(len(chunk) + 2) == chunk + b"\r\n"
            self.send_response(int(self.path.rsplit("/", 1)[-1]))
            self.send_header("Location", "../done")
            self.send_header("Content-Length", "4")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(b"stop")
            done[self.path] += 1
            return
        if self.headers.get("x-case") == "redirect":
            self.case = "redirect"
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert body["query"] == "query Ready{ready}" and body["variables"] == {}
            assert self.headers["x-senketsu-meta-ctx-tenant"] == "InRlc3Qi"
            assert self.headers["traceparent"].startswith("00-")
            if self.path == "/base/gql":
                self.server.moved = (body, self.headers["traceparent"])
                self.send_response(308)
                self.send_header("Location", "next")
                self.send_header("Content-Length", "0")
                self.send_header("Connection", "close")
                self.end_headers()
            else:
                assert self.path == "/base/next" and self.server.moved == (body, self.headers["traceparent"])
                self.reply(200, {"data": {"ready": True}})
            done[self.path] += 1
            return
        case = self.start_case()
        assert self.headers.get_content_type() == "application/json"
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if case == "raw-query":
            assert body == {"operationName": "B", "query": "query A{ready} query B{flag:ready}", "variables": {}}
            self.reply(200, {"data": {"flag": True}})
        elif case in ("mutation", "raw-mutation"):
            assert body["query"].startswith("mutation Save") and "Ready" not in body["query"]
            assert body["variables"] == {"id": "42"}
            assert body.get("operationName") == ("Save" if case == "mutation" else None)
            self.reply(200, {"data": {"save": True}})
        else:
            assert body == {"operationName": "Ready", "query": "query Ready{ready}", "variables": {}}
            if case == "query":
                self.reply(200, {"data": {"ready": True}})
            elif case in ("partial", "unknown", "status"):
                code = "NOT_AN_ERROR" if case == "unknown" else "Not_Found"
                self.reply(429 if case == "status" else 200, {"data": {"ready": True}, "errors": [
                    {"message": "private", "extensions": {"code": code}, "opaque": {"n": 1}},
                    {"message": "more", "extensions": {"code": "ABORTED"}},
                ]})
            elif case == "plain-error":
                self.reply(502, {"code": "aborted", "message": "private"})
            else:
                self.reply(200, {"data": {"ready": "no"}} if case == "invalid" else {})
        done[case] += 1

    def read_frame(self):
        header = self.rfile.read(2)
        assert len(header) == 2 and header[0] & 240 == 128 and header[1] & 128
        size = header[1] & 127
        if size == 126:
            size = struct.unpack("!H", self.rfile.read(2))[0]
        assert size < 8192
        mask = self.rfile.read(4)
        payload = self.rfile.read(size)
        assert len(payload) == size
        return header[0] & 15, bytes(b ^ mask[i % 4] for i, b in enumerate(payload))

    def receive(self):
        op, data = self.read_frame()
        assert op == 1
        return json.loads(data)

    def send(self, message):
        self.wfile.write(frame(1, encode(message)))

    def close(self, code=1000):
        op, data = self.read_frame()
        assert op == 8 and struct.unpack("!H", data[:2])[0] == code
        if self.case not in ("ack-close", "normal-close", "abnormal", "bad-frame"):
            self.wfile.write(frame(8, data))
        assert not self.rfile.read(1)

    def do_GET(self):
        if self.path != "/base/gql":
            self.check_tls()
            if self.path not in ("/base/batch", "/outside", "/base/idle", "/base/tiny"):
                assert self.headers["x-senketsu-meta-ctx-tenant"] == "InRlc3Qi"
            if self.path == "/base/pool":
                assert self.request is self.server.pooled
                self.wfile.write(b"HTTP/1.1 103 Early Hints\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n42")
            elif self.path == "/base/truncated":
                self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n42")
                self.close_connection = True
            elif self.path == "/base/oversized":
                self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 1048577\r\n\r\n")
                self.close_connection = True
            elif self.path == "/base/lost-eof":
                self.wfile.write(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n42")
                self.close_connection = True
            elif self.path == "/base/slow":
                assert not self.rfile.read(1)
                self.close_connection = True
            elif self.path == "/base/cross":
                assert self.headers["Authorization"] == "fixture"
                self.send_response(307)
                self.send_header("Location", f"https://127.0.0.1:{self.server.server_port}/outside")
                self.send_header("Content-Length", "0")
                self.end_headers()
            elif self.path == "/outside":
                assert self.headers["Host"] == f"127.0.0.1:{self.server.server_port}"
                assert not {"authorization", "traceparent", "x-senketsu-meta-ctx-tenant"}.intersection(
                    name.lower() for name in self.headers)
                self.case = "outside"
                self.reply(200, 42)
            elif self.path == "/base/idle":
                self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n4")
                assert not self.rfile.read(1)
                self.close_connection = True
            elif self.path == "/base/tiny":
                self.case = "tiny"
                self.reply(200, 42)
            elif self.path == "/base/downgrade":
                self.wfile.write(b"HTTP/1.1 302 Found\r\nConnection: close\r\nLocation: http://127.0.0.1/never\r\nContent-Length: 0\r\n\r\n")
                self.close_connection = True
            else:
                assert self.path in ("/base/done", "/base/batch")
                assert "Transfer-Encoding" not in self.headers
                self.wfile.write(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\n4\r\n1\r\n2\r\n0\r\n\r\n")
            done[self.path] += 1
            return
        case = self.start_case()
        assert self.headers["Upgrade"].lower() == "websocket"
        assert self.headers["Sec-WebSocket-Version"] == "13"
        assert self.headers["Sec-WebSocket-Protocol"] == protocol
        key = self.headers["Sec-WebSocket-Key"]
        assert len(base64.b64decode(key)) == 16
        if case == "rejected":
            self.reply(401, {"code": "unauthenticated", "message": "token expired"})
        elif case == "upgrade-timeout":
            assert not self.rfile.read(1)
        else:
            self.send_response(101)
            self.send_header("Connection", "Upgrade")
            self.send_header("Upgrade", "websocket")
            self.send_header("X-Gql-Sub", "ok")
            if case != "no-protocol":
                self.send_header("Sec-WebSocket-Protocol", "graphql-ws" if case == "wrong-protocol" else protocol)
            accept = hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
            self.send_header("Sec-WebSocket-Accept", base64.b64encode(accept).decode())
            self.end_headers()
            self.session(case)
        done[case] += 1

    def session(self, case):
        if case == "wrong-protocol":
            assert not self.rfile.read(1)
            return
        if case == "no-protocol":
            self.close()
            return
        assert self.receive() == {"type": "connection_init"}
        if case == "bad-ack":
            self.wfile.write(frame(1, b"{"))
            self.close()
            return
        if case == "timeout":
            start = time.monotonic()
            for _ in range(3):
                self.send({"type": "ping"})
                assert self.receive() == {"type": "pong"}
                time.sleep(0.05)
            self.close()
            assert 0.15 <= time.monotonic() - start < 1.0
            return
        if case == "ack-close":
            self.wfile.write(frame(8, struct.pack("!H", 4403)))
            self.close(4403)
            return
        self.wfile.write(frame(9, b"before"))
        assert self.read_frame() == (10, b"before")
        self.send({"type": "ping"})
        assert self.receive() == {"type": "pong"}
        self.send({"type": "connection_ack"})
        sub = self.receive()
        assert sub["type"] == "subscribe" and sub["id"] == "1"
        payload = sub["payload"]
        if case == "raw":
            assert payload == {"query": 'subscription { tick(userID:"raw") { count } }', "variables": {}}
        else:
            query = payload["query"]
            assert payload["operationName"] == "OnTick" and payload["variables"] == {"userID": "42"}
            assert "subscription OnTick" in query and "fragment Details" in query and "update:tick" in query
            assert "Ready" not in query and "Save" not in query
        item = {"type": "next", "id": "1", "payload": {"data": {"update": {"id": "42", "count": 1, "note": None}}}}
        complete = {"type": "complete", "id": "1"}
        if case in ("normal", "iter", "recovered", "tls"):
            for kind in ("next", "complete", "error"):
                self.send({"type": kind, "id": "other"})
            data = encode(item)
            self.wfile.write(frame(1, data[:20], False) + frame(9, b"between") + frame(0, data[20:]))
            assert self.read_frame() == (10, b"between")
            self.send({"type": "ping"})
            assert self.receive() == {"type": "pong"}
            item["payload"]["data"]["update"].update(count=2, note="ready")
            self.wfile.write(frame(2, b"ignore") + frame(1, encode(item)) + frame(1, encode(complete)))
            self.close()
            return
        if case == "lost":
            return
        if case in ("normal-close", "abnormal"):
            code = 1000 if case == "normal-close" else 4403
            self.wfile.write(frame(8, struct.pack("!H", code) + b"private"))
            self.close(code)
            return
        if case == "bad-frame":
            self.wfile.write(b"\x81\x80\x00\x00\x00\x00")
            self.close(1002)
            return
        if case == "raw":
            self.send({"type": "next", "id": "1", "payload": {"data": {"tick": {"count": 5}}}})
        elif case in ("close", "drop", "backpressure"):
            self.wfile.write(frame(1, encode(item)) * (64 if case == "backpressure" else 1))
        elif case == "malformed":
            self.wfile.write(frame(1, b"{bad"))
        elif case == "bad-data":
            item["payload"]["data"]["update"]["count"] = "nan"
            self.send(item)
        elif case == "denied":
            self.send({"type": "error", "id": "1", "payload": errors})
        elif case == "ws-partial":
            item["payload"]["errors"] = errors
            self.send(item)
        elif case == "missing":
            self.send({"type": "next", "id": "1", "payload": {}})
        else:
            assert case in ("silent", "blocked")
        assert self.receive() == complete
        self.close()


class Server(ThreadingHTTPServer):
    daemon_threads = False

    def handle_error(self, request, client_address):
        failures.append(traceback.format_exc())


class StalledHandshake(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(3)
        assert self.request.recv(16384)
        while self.request.recv(16384):
            pass
        done["handshake-timeout"] += 1


with (Server(("127.0.0.1", 0), Service) as plain, Server(("127.0.0.1", 0), Service) as secure,
      Server(("127.0.0.1", 0), StalledHandshake) as stalled):
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain("server.pem", "server.key")
    tls.set_alpn_protocols(["http/1.1"])
    tls.set_servername_callback(lambda conn, name, ctx: setattr(conn, "fixture_name", name))
    secure.socket = tls.wrap_socket(secure.socket, server_side=True)
    for service in (plain, secure, stalled):
        threading.Thread(target=service.serve_forever, daemon=True).start()
    try:
        client = subprocess.run(["./caller"], timeout=45, env={
            "SENKETSU_SERVICE_USERS": f"http://127.0.0.1:{plain.server_port}/base",
            "SENKETSU_SERVICE_SECURE": f"https://127.0.0.1:{secure.server_port}/base",
            "SENKETSU_SERVICE_BOOK_STORE": f"https://api.test:{secure.server_port}/base",
            "HTTPS_PORT": str(secure.server_port),
            "STALL_PORT": str(stalled.server_port),
            "SSL_CERT_FILE": "ca.pem",
        })
    finally:
        for service in (plain, secure, stalled):
            service.shutdown()

expected = """query mutation raw-query raw-mutation partial unknown status plain-error empty invalid normal iter raw
/base/gql /base/next /base/gql /base/next
close drop backpressure silent blocked malformed bad-data bad-frame lost denied ws-partial missing abnormal normal-close
no-protocol wrong-protocol bad-ack timeout upgrade-timeout rejected ack-close recovered tls""".split()
expected += """query mutation raw-query raw-mutation partial unknown status plain-error empty invalid
/base/gql /base/next /base/pool reuse /base/truncated /base/oversized /base/lost-eof /base/slow /base/downgrade
/base/upload/303 /base/upload/307 /base/done /base/done producer /base/batch
handshake-timeout openapi /base/cross /outside /base/idle /base/tiny
wrong-protocol timeout rejected raw close silent recovered tls""".split()
assert not failures, failures
assert client.returncode == 0 and done == collections.Counter(expected), done
print(f"GraphQL: {len(expected)} real HTTP, WS and WSS calls closed and verified")
