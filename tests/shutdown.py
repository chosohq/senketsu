import contextlib
import fcntl
import http.client
import json
import os
import signal
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


binary, postgres, storefront = sys.argv[1:]
psql = ["docker", "exec", postgres, "psql", "-XAtq", "-v", "ON_ERROR_STOP=1", "-U", "postgres", "_shutdown_test", "-c"]
port = int(os.environ["PORT"])
storage = os.environ["SENKETSU_STORAGE"]
os.makedirs(storage)


def query(statement):
    return subprocess.check_output([*psql, statement], text=True, timeout=8).strip()


def redis_clients():
    cache = urlsplit(os.environ["SENKETSU_CACHE_SESSIONS"])
    with socket.create_connection((cache.hostname, cache.port), timeout=3) as client:
        client.sendall(b"CLIENT LIST\r\n")
        with client.makefile("rb") as stream:
            size = stream.readline()
            assert size.startswith(b"$")
            return len(stream.read(int(size[1:])).splitlines()) - 1


def until(predicate):
    deadline = time.monotonic() + 10
    while not predicate():
        if time.monotonic() > deadline:
            raise AssertionError("condition not reached")
        time.sleep(0.025)


class Collector(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        assert self.path == "/v1/traces"
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        spans = [span for group in payload["resourceSpans"] for scope in group["scopeSpans"] for span in scope["spans"]]
        assert spans and all(int(span["endTimeUnixNano"]) > 0 for span in spans)
        clients = query("SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND client_addr IS NOT NULL")
        if clients == "0":
            assert redis_clients() == 0
        self.server.spans.extend(spans)
        self.server.batches.append((clients, [span["name"] for span in spans]))
        if self.server.hold.wait(10):
            self.send_response(self.server.status)
            self.send_header("Content-Length", "0")
            self.end_headers()


@contextlib.contextmanager
def process(*args, budget=5000, status=200, hold=False, entry=binary):
    with ThreadingHTTPServer(("127.0.0.1", 0), Collector) as sink:
        sink.batches = []
        sink.spans = []
        sink.status = status
        sink.hold = threading.Event()
        if not hold:
            sink.hold.set()
        threading.Thread(target=sink.serve_forever, args=(0.025,), daemon=True).start()
        env = {name: os.environ[name] for name in ("PORT", "SENKETSU_DB_ORDERS", "SENKETSU_CACHE_SESSIONS", "SENKETSU_STORAGE")}
        env.update(TEST_COLLECTOR_PORT=str(sink.server_port), SENKETSU_SHUTDOWN_MS=str(budget), BLOOD_THREADS="1")
        with subprocess.Popen([entry, *args], env=env, stderr=subprocess.PIPE, text=True) as child:
            try:
                yield child, sink
            finally:
                if child.poll() is None:
                    child.kill()
                sink.hold.set()
                sink.shutdown()


def finish(child, code=0, diagnostic=""):
    child.wait(timeout=9)
    error = child.stderr.read()
    assert child.returncode == code and diagnostic in error, (child.returncode, error)


def request(path):
    with contextlib.closing(http.client.HTTPConnection("127.0.0.1", port, timeout=5)) as conn:
        conn.request("GET", path, headers={"Connection": "close"})
        response = conn.getresponse()
        response.read()
        return response.status


def ready():
    try:
        return request("/readyz") == 200
    except ConnectionRefusedError:
        return False


def refused():
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return False
    except ConnectionRefusedError:
        return True


@contextlib.contextmanager
def block(statement):
    with subprocess.Popen([*psql, f"BEGIN; {statement}; SELECT pg_sleep(30)"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as holder:
        sleeping = "FROM pg_stat_activity WHERE datname=current_database() AND wait_event='PgSleep'"
        try:
            until(lambda: query("SELECT count(*) " + sleeping) == "1")
            yield
        finally:
            query("SELECT pg_terminate_backend(pid) " + sleeping)
            holder.wait(timeout=5)


def blocked():
    return query("SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND wait_event_type='Lock'") == "1"


def stop_during_write(child, budget_ms):
    until(blocked)
    with socket.create_connection(("127.0.0.1", port), timeout=1) as queued:
        start = time.monotonic()
        child.terminate()
        with contextlib.suppress(ConnectionResetError):
            assert queued.recv(1) == b"", "unexpected response on queued connection"
    assert refused(), "listener still accepting connections after dropping the queued socket"
    assert child.poll() is None and time.monotonic() - start < budget_ms / 1000, "intake not fenced during drain"
    return start


def post():
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=6)
    conn.request("POST", "/orders", '{"shopper":"drain","total":11,"currency":"IDR"}',
                 {"Content-Type": "application/json", "Connection": "close"})
    return conn


def check_receipt(sink, publish):
    assert sink.batches == [("0", ["SUB issue-receipt", "bucket"])]
    consumer, write = sink.spans
    assert consumer["traceId"] == publish["traceId"] == write["traceId"]
    assert consumer["parentSpanId"] == publish["spanId"]
    assert write["parentSpanId"] == consumer["spanId"]
    assert all(attr["key"] != "senketsu.resource" for attr in write["attributes"])


with process() as (child, sink):
    until(ready)
    with socket.create_connection(("127.0.0.1", port), timeout=6) as early:
        early.sendall(b"GET /orders HTTP/1.1\r\nHost: localhost\r\n")
        assert ready()
        with block("LOCK orders IN ACCESS EXCLUSIVE MODE"):
            active = post()
            stop_during_write(child, 5000)
            child.send_signal(signal.SIGINT)
            early.sendall(b"Connection: close\r\n\r\n")
            assert child.poll() is None and not sink.batches
        with contextlib.closing(active), active.getresponse() as response:
            assert response.status == 201 and json.load(response)["id"] == 1
        with early.makefile("rb") as reply:
            assert reply.readline().startswith(b"HTTP/1.1 503 ")
    finish(child)
    assert query("SELECT count(*) FROM orders") == "1"
    assert query("SELECT attempt FROM senketsu_deliveries") == "0"
    assert len(sink.batches) == 1
    clients, names = sink.batches[0]
    assert clients == "0" and names.count("POST /orders") == 1 and "INSERT orders" in names and "GET /orders" not in names
    publish, = [span for span in sink.spans if span["name"] == "PUBLISH order-placed"]

query("""
    INSERT INTO senketsu_deliveries(topic,subscription,message_id,position,ordering_key,payload,context)
    SELECT topic,subscription,nextval('senketsu_broker_seq'),position+1,ordering_key,payload,context FROM senketsu_deliveries;
    CREATE FUNCTION pause_ack() RETURNS trigger AS $$
    BEGIN PERFORM pg_advisory_xact_lock(421); RETURN OLD; END;
    $$ LANGUAGE plpgsql;
    CREATE TRIGGER pause_ack BEFORE DELETE ON senketsu_deliveries FOR EACH ROW EXECUTE FUNCTION pause_ack()
""")
with contextlib.ExitStack() as stack:
    with block("SELECT pg_advisory_xact_lock(421)"):
        child, sink = stack.enter_context(process("receipts"))
        until(blocked)
        assert refused()
        child.terminate()
        assert query("SELECT count(*) FROM senketsu_deliveries WHERE lease_token IS NOT NULL") == "1"
        assert child.poll() is None and not sink.batches
    finish(child)
    assert query("SELECT attempt FROM senketsu_deliveries") == "0"
    check_receipt(sink, publish)

with open(os.path.join(storage, "invoices.lock"), "rb") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    with process("receipts", budget=300) as (child, sink):
        until(lambda: query("SELECT count(*) FROM senketsu_deliveries WHERE lease_token IS NOT NULL") == "1")
        start = time.monotonic()
        child.terminate()
        finish(child, 1, "drain deadline exceeded")
        assert 0.28 < time.monotonic() - start < 5
        assert not sink.batches and query("SELECT attempt FROM senketsu_deliveries") == "1"

query("UPDATE senketsu_deliveries SET lease_until=now(), available_at=now()")
with process("receipts") as (child, sink):
    until(lambda: query("SELECT count(*) FROM senketsu_deliveries") == "0")
    child.send_signal(signal.SIGINT)
    finish(child)
    check_receipt(sink, publish)

with process(budget=300, hold=True) as (child, sink):
    until(ready)
    assert request("/orders") == 200
    with block("LOCK orders IN ACCESS EXCLUSIVE MODE"):
        active = post()
        start = stop_during_write(child, 300)
        until(lambda: sink.batches)
        assert child.poll() is None and time.monotonic() - start >= 0.28
        sink.hold.set()
        finish(child, 1, "drain deadline exceeded")
        assert time.monotonic() - start < 5
        active.close()
    assert len(sink.batches) == 1
    assert "GET /orders" in sink.batches[0][1] and "POST /orders" not in sink.batches[0][1]

with process(budget=300, hold=True) as (child, sink):
    until(ready)
    assert request("/orders") == 200
    child.terminate()
    until(lambda: sink.batches)
    time.sleep(0.35)
    sink.hold.set()
    finish(child, 1, "Timeout")
    assert len(sink.batches) == 1 and sink.batches[0][0] == "0"

for status, diagnostic in [(503, "Failed"), (200, "final export exceeded")]:
    with process(status=status, hold=status == 200) as (child, sink):
        until(ready)
        assert query("SELECT count(*) FROM orders") == "1"
        assert request("/orders") == 200
        start = time.monotonic()
        child.terminate()
        finish(child, 1, diagnostic)
        assert len(sink.batches) == 1 and sink.batches[0][0] == "0"
        if status == 200:
            assert 4.9 < time.monotonic() - start < 8

with process(budget="invalid") as (child, sink):
    finish(child, 1, "Invalid SENKETSU_SHUTDOWN_MS")
    assert refused() and not sink.batches

with socket.create_server(("127.0.0.1", port)):
    with process() as (child, sink):
        finish(child, 1, "HTTP server failed")
        assert not sink.batches

for budget, success in [(300, False), (5000, True)]:
    with process(budget=budget, entry=storefront) as (child, sink):
        until(ready)
        with block("LOCK orders IN ACCESS EXCLUSIVE MODE"):
            active = post()
            start = stop_during_write(child, budget)
            if not success:
                finish(child, 1, "drain deadline exceeded")
                assert 0.28 < time.monotonic() - start < 5
        if success:
            with active.getresponse() as response:
                assert response.status == 201
            finish(child)
        active.close()
        assert not sink.batches
        assert query("SELECT count(*) FROM orders") == ("2" if success else "1")

print("Shutdown: held SQL write, intake fence, leased worker/restart, final OTLP, timeout and collector failures passed")
