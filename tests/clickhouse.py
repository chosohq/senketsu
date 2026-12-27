import os
import socket
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit


header = b"\x01\x01n\x06UInt16"
first = header + b"\x01\x00\x02\x00\x03"
calls = []
closed = []


class Peer(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_POST(self):
        query = parse_qs(urlsplit(self.path).query)
        request = query["query_id"][0]
        assert self.rfile.read(int(self.headers["Content-Length"])) == b"SELECT n"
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
