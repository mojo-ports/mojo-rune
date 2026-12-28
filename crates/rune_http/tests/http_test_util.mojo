# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-http/tests/http11.rs and https_proxy.rs (test helpers: spawn_once, read_request_head)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Loopback test server for the rune-http network tests.

Rust spawns a thread per test with a closure that reads and writes a socket. Here a pthread runs
a C-ABI function over a `ServerJob`: a script of steps (write bytes, sleep, read a body, hold the
connection open) plus the request heads it captured. Assertions on the request run in the test
thread after `join()`, because the Rust closures' asserts run in the server thread.

Deviations from Rust:
- Closures become step lists. Where a Rust handler waited on a channel (a stalled peer), the step
  is a fixed sleep (`hold`) that is longer than the client's timeout.
- Every accepted connection gets a 5 s deadline on its reads and writes (SO_RCVTIMEO in Rust).
"""

from std.ffi import external_call
from std.time import perf_counter_ns, sleep
from rune_objc.runtime.mod import fn_addr
from rune_http.http_error import HttpError
from rune_http.http_headers import read_head
from rune_http.http_stream import TlsConnector
from rune_http.http_stream import Conn, deadline_after
from rune_http.http_tcp import tcp_accept, tcp_listen_loopback, tcp_readable, tcp_set_nonblocking
from rune_unix.fd import OwnedFd

comptime _F_THREAD = def(Int) thin abi("C") -> Int
comptime STEP_WRITE = 0
comptime STEP_HOLD = 1  # sleep for `ms`, keeping the connection open
comptime STEP_READ_BODY = 2  # read until `body_bytes` holds `n` bytes (seed first, then socket)
comptime STEP_WRITE_EACH = 3  # one byte per write; sleep 1 ms after the indices in `sleep_at`
comptime STEP_WRITE_PORT = 4  # like STEP_WRITE, with "{port}" replaced by the server's port
comptime STEP_READ_HEAD = 5  # read another request head on the same connection (recorded in heads)
comptime NS_PER_MS_TEST: Int = 1000000


struct Step(Copyable):
    var kind: Int
    var data: List[UInt8]
    var n: Int
    var sleep_at: List[Int]

    def __init__(out self, kind: Int, var data: List[UInt8], n: Int, var sleep_at: List[Int]):
        self.kind = kind
        self.data = data^
        self.n = n
        self.sleep_at = sleep_at^


def write_port_step(s: String) -> Step:
    return Step(STEP_WRITE_PORT, List[UInt8](s.as_bytes()), 0, List[Int]())


def write_step(s: String) -> Step:
    return Step(STEP_WRITE, List[UInt8](s.as_bytes()), 0, List[Int]())


def hold_step(ms: Int) -> Step:
    return Step(STEP_HOLD, List[UInt8](), ms, List[Int]())


def read_head_step() -> Step:
    return Step(STEP_READ_HEAD, List[UInt8](), 0, List[Int]())


def read_body_step(n: Int) -> Step:
    return Step(STEP_READ_BODY, List[UInt8](), n, List[Int]())


def write_each_step(s: String, var sleep_at: List[Int]) -> Step:
    return Step(STEP_WRITE_EACH, List[UInt8](s.as_bytes()), 0, sleep_at^)


struct ServerJob(Movable):
    var listener: Int32
    var accepts: Int  # connections to serve, each with a request head unless read_head is False
    var read_head: Bool
    var port: Int
    var steps: List[Step]
    var heads: List[String]  # request heads in arrival order
    var body_bytes: List[UInt8]
    var extra_accepts: Int  # connections that arrived after the script (checked after 50 ms)
    var done: Bool

    def __init__(out self, listener: Int32, port: Int, accepts: Int, read_head: Bool, var steps: List[Step]):
        self.listener = listener
        self.port = port
        self.accepts = accepts
        self.read_head = read_head
        self.steps = steps^
        self.heads = List[String]()
        self.body_bytes = List[UInt8]()
        self.extra_accepts = 0
        self.done = False


def _replace_port(data: List[UInt8], port: Int) -> List[UInt8]:
    var text = String(unsafe_from_utf8=data)
    var out = String()
    var parts = text.split("{port}")
    for i in range(len(parts)):
        if i > 0:
            out += String(port)
        out += String(parts[i])
    return List[UInt8](out.as_bytes())


def _run_steps(mut conn: Conn, mut job_body: List[UInt8], steps: List[Step], mut seed: List[UInt8], port: Int, mut heads: List[String]) raises:
    for st in steps:
        if st.kind == STEP_WRITE:
            _ = conn.write(st.data)
        elif st.kind == STEP_READ_HEAD:
            var raw = read_head(conn, seed, 64 * 1024)
            heads.append(String(unsafe_from_utf8=raw))
        elif st.kind == STEP_WRITE_PORT:
            _ = conn.write(_replace_port(st.data, port))
        elif st.kind == STEP_HOLD:
            _sleep_ms(st.n)
        elif st.kind == STEP_READ_BODY:
            var pos = 0
            while len(job_body) < st.n:
                if pos < len(seed):
                    job_body.append(seed[pos])
                    pos += 1
                    continue
                var buf = List[UInt8](length=st.n - len(job_body), fill=0)
                try:
                    var got = conn.read(buf, st.n - len(job_body))
                    if got == 0:
                        break
                    for i in range(got):
                        job_body.append(buf[i])
                except e:
                    break
            seed = List[UInt8]()
        elif st.kind == STEP_WRITE_EACH:
            for i in range(len(st.data)):
                var one = List[UInt8]()
                one.append(st.data[i])
                _ = conn.write_some(one, 0)
                for k in st.sleep_at:
                    if k == i:
                        _sleep_ms(1)


def _sleep_ms(ms: Int):
    sleep(Float64(ms) / 1000.0)


def _serve_job(arg: Int) abi("C") -> Int:
    var job = Pointer[ServerJob, MutAnyOrigin](unsafe_from_address=arg)
    var served = 0
    while served < job[].accepts:
        var fd: OwnedFd
        try:
            fd = tcp_accept(job[].listener)
        except e:
            break
        var conn = Conn(fd^)
        conn.deadline_ns = deadline_after(Int(perf_counter_ns()), 5000 * NS_PER_MS_TEST)
        var seed = List[UInt8]()
        if job[].read_head:
            try:
                var raw = read_head(conn, seed, 64 * 1024)
                job[].heads.append(String(unsafe_from_utf8=raw))
            except e:
                job[].heads.append(String())
        var body = List[UInt8]()
        var extra = List[String]()
        try:
            _run_steps(conn, body, job[].steps, seed, job[].port, extra)
        except e:
            pass
        for h in extra:
            job[].heads.append(h)
        for b in body:
            job[].body_bytes.append(b)
        served += 1
        # Connection closes when conn goes out of scope.
    _sleep_ms(50)
    try:
        if tcp_readable(job[].listener, 0):
            job[].extra_accepts += 1
    except e:
        pass
    job[].done = True
    return 0


struct Server(Movable):
    """A started loopback server. `join()` waits for the script; then read `job()` fields."""

    var port: Int
    var holder: List[ServerJob]
    var tid: List[Int]
    var listener: OwnedFd
    var joined: Bool

    def __init__(out self, var listener: OwnedFd, port: Int, var job: ServerJob):
        self.listener = listener
        self.port = port
        self.holder = List[ServerJob]()
        self.holder.append(job^)
        self.tid = List[Int](length=1, fill=0)
        self.joined = False

    def start(mut self) raises:
        """Starts the server thread. The job must not move afterwards (its List buffer is the address)."""
        var rc = external_call["pthread_create", Int32](
            Int(self.tid.unsafe_ptr()), 0, fn_addr[_F_THREAD](_serve_job), Int(self.holder.unsafe_ptr())
        )
        if rc != 0:
            raise Error("pthread_create failed for test server")

    def join(mut self):
        if not self.joined:
            _ = external_call["pthread_join", Int32](self.tid[0], 0)
            self.joined = True

    def heads(self) -> List[String]:
        return self.holder[0].heads.copy()

    def body_bytes(self) -> List[UInt8]:
        return self.holder[0].body_bytes.copy()

    def extra_accepts(self) -> Int:
        return self.holder[0].extra_accepts

    def accepted(self) -> Int:
        return len(self.holder[0].heads) if self.holder[0].read_head else self.holder[0].accepts


def serve_once(var steps: List[Step], read_head: Bool = True) raises -> Server:
    """Binds an ephemeral loopback port, serves one connection with `steps`, and starts the thread."""
    var lst = tcp_listen_loopback(False)
    var listener = lst[0].copy()
    var port = lst[1]
    var job = ServerJob(listener.raw(), port, 1, read_head, steps^)
    var srv = Server(listener^, port, job^)
    srv.start()
    return srv^


def serve_n(var steps: List[Step], accepts: Int) raises -> Server:
    """Like serve_once but serves `accepts` connections, each running the same script."""
    var lst = tcp_listen_loopback(False)
    var listener = lst[0].copy()
    var port = lst[1]
    var job = ServerJob(listener.raw(), port, accepts, True, steps^)
    var srv = Server(listener^, port, job^)
    srv.start()
    return srv^


def listen_nonblocking_loopback() raises -> Tuple[OwnedFd, Int]:
    """A bound, listening socket with no server thread (for 'nothing dialed' assertions)."""
    var lst = tcp_listen_loopback(False)
    tcp_set_nonblocking(lst[0].raw(), True)
    return lst^


struct RecordingTls(TlsConnector):
    """Records the host of every upgrade (Rust RecordingTls)."""

    var hosts: List[String]

    def __init__(out self):
        self.hosts = List[String]()

    def available(self) -> Bool:
        return True

    def connect(mut self, host: String, var stream: Conn) raises HttpError -> Conn:
        self.hosts.append(host)
        return stream^


