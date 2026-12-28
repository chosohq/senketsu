import os
import socket
import subprocess
import sys
import threading
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, unquote_to_bytes, urlsplit


header = b"\x01\x01n\x06UInt16"
first = header + b"\x01\x00\x02\x00\x03"
calls = []
closed = []
writes = []


def drop_write_reply(path, query, request, data):
    port, host, phase = os.environ["SENKETSU_CLICKHOUSE_TEST"].split(":")
    assert phase == "install" and query["database"] == [f"ch_test_{host}"]
    assert query["wait_end_of_query"] == ["1"] and "session_id" not in query
    assert query["mutations_sync"] == query["alter_sync"] == ["1"]
    assert query["async_insert"] == ["0"] and query["wait_for_async_insert"] == ["1"]
    if request == "lost-exec":
        assert data == b"INSERT INTO losses (id, payload) VALUES ({id:UInt8}, {v:String})"
        assert query["param_id"] == ["1"]
        wire = dict(pair.split("=", 1) for pair in urlsplit(path).query.split("&"))
        assert unquote_to_bytes(wire["param_v"]) == b"\xff'\\t\\n\\0\\\\&+"
    else:
        assert request == "lost-insert"
        assert query["query"] == ["INSERT INTO `losses` (`id`, `payload`) FORMAT JSONEachRow"]
        assert data == b'{"id":2,"payload":"batch"}\n'
    conn = HTTPConnection("127.0.0.1", int(port), timeout=10)
    try:
        conn.request("POST", path, data)
        response = conn.getresponse()
        assert response.status == 200 and response.read() == b""
        assert response.getheader("X-ClickHouse-Query-Id") == request
        writes.append(request)
    finally:
        conn.close()


class Peer(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_POST(self):
        query = parse_qs(urlsplit(self.path).query)
        request = query["query_id"][0]
        data = self.rfile.read(int(self.headers["Content-Length"]))
        if request.startswith("lost-"):
            self.close_connection = True
            drop_write_reply(self.path, query, request, data)
            return
        assert data == b"SELECT n"
        assert query["readonly"] == ["2"]
        calls.append(request)
        self.close_connection = True
        self.send_response(200)
        self.send_header("X-ClickHouse-Query-Id", request)
        if request == "oversized":
            self.send_header("Content-Length", str(1048577))
            self.end_headers()
            return
        if request == "tagged":
            self.send_header("X-ClickHouse-Exception-Tag", "custom-tag")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for chunk in [header + b"\x01\x00\r\n__exc", b"eption__\r\ncustom-tag\r\nCo",
                          b"de: 395. DB::Exception: boom (THROWN)\n24 custom-tag"]:
                self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
            self.wfile.write(b"0\r\n\r\n")
            return
        self.send_header("Content-Length", str(len(first) + 1))
        self.end_headers()
        self.wfile.write(first)
        if request == "recover":
            self.wfile.write(b"\x00")
        elif request == "withheld":
            self.connection.settimeout(3)
            if self.connection.recv(1) == b"":
                closed.append(request)


with HTTPServer(("127.0.0.1", 0), Peer) as peer, socket.socket() as down:
    down.bind(("127.0.0.1", 0))
    worker = threading.Thread(target=peer.serve_forever, daemon=True)
    worker.start()
    control = f"{peer.server_port}:{down.getsockname()[1]}"
    try:
        subprocess.run([sys.argv[1], "--frozen", "test", "-k", "clickhouse", "--timeout", "60"],
                       env={**os.environ, "SENKETSU_FETCH_PEER": control}, check=True)
    finally:
        peer.shutdown()
        worker.join()
    assert calls == ["withheld", "broken", "oversized", "tagged", "recover"], calls
    assert closed == ["withheld"], closed
    assert writes == ["lost-exec", "lost-insert"], writes
