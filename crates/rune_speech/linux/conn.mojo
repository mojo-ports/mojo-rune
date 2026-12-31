# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Threaded SSIP connection: one reader thread and one writer thread per connection, joined through
a retirement list exactly as the Rust `ConnSlot` design does.

Rust to Mojo mapping (all state lives on the heap, so its address is stable and Ints carry it):
- `Arc<Mutex<ConnSlot>>` is a heap `Hub`. Its `m` mutex guards every field of the hub and of every
  `ConnIO` it owns. `cv` is notified on every state change, so waiters loop on their predicate.
- `Arc<AtomicBool>` disconnected / shutting_down flags and the `mpsc` channels live in `ConnIO`, which
  is reference counted (`refs`): the `Connection`, the reader, the writer, and any `CmdRx` or test
  handle each hold one reference. The fd is closed when the last reference goes.
- `JoinHandle` is a `Worker`: a `ThreadHandle` plus a `done` cell the thread sets before it returns, so
  `is_finished` is a read of that cell (rune_thread has no `is_finished`).
- `mpsc::Sender<Cmd>` is the `ConnIO.cmds` queue with `tx_alive`; `Receiver` is `CmdRx` with `rx_alive`.
- Events the Rust sink delivers from a reader thread go to `Hub.outbox`. The app drains it with
  `pump` and every backend call, so the Speech engine still runs single-threaded.

Thread rules: thread bodies are `spawn_job` closures that capture Ints only. Nothing in a thread raises.
"""

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc
from std.time import perf_counter_ns
from rune_speech.linux.dial import dial
from rune_speech.linux.sock import close_fd, recv_into, send_all, send_text, shutdown_fd
from rune_speech.linux.ssip import (
    SsipEndpoint,
    SsipEvent,
    SsipParser,
    SsipReply,
    build_ssml_with_marks,
    dot_stuff_payload,
    map_pitch,
    map_rate,
    map_volume,
    parse_msg_id,
    parse_voice_list,
    parse_word_mark,
    sanitize_command_arg,
)
from rune_speech.model import (
    SpeechError,
    SpeechErrorKind,
    SpeechEvent,
    SpeechEventKind,
    SpeechOptions,
    SpeechVoice,
    UtteranceId,
)
from rune_thread.job import ThreadHandle, spawn_job
from rune_thread.sync import Condvar, Mutex
from rune_thread.thread import current_id, read_int, write_int


comptime SHUTDOWN_ACK_TIMEOUT_MS: Int = 500
comptime READY_EXTRA_MS: Int = 100
comptime RECV_CHUNK: Int = 4096

comptime REPLY_OK: Int = 0
comptime REPLY_TIMEOUT: Int = 1
comptime REPLY_CLOSED: Int = 2

comptime CMD_SPEAK: Int = 0
comptime CMD_PAUSE: Int = 1
comptime CMD_RESUME: Int = 2
comptime CMD_STOP: Int = 3
comptime CMD_REFRESH: Int = 4
comptime CMD_SHUTDOWN: Int = 5

comptime OUT_OK: Int = 0
comptime OUT_TRANSPORT: Int = 1
comptime OUT_REJECTED: Int = 2

comptime READY_PENDING: Int = 0
comptime READY_OK: Int = 1
comptime READY_FAILED: Int = 2

comptime RX_OK: Int = 0
comptime RX_EMPTY: Int = 1
comptime RX_DISCONNECTED: Int = 2


# ---- small helpers ---------------------------------------------------------


def line_string(buf: List[UInt8], end: Int) -> String:
    """Bytes [0, end) as a String. Bytes >= 0x80 become '?', so the result is always valid UTF-8."""
    var out = List[UInt8](capacity=end)
    for i in range(end):
        var c = buf[i]
        out.append(c if c < 0x80 else UInt8(63))
    return String(unsafe_from_utf8=Span(out))


def to_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for c in s.as_bytes():
        out.append(c)
    return out^


def _failed_event(id: UInt64, message: String) -> SpeechEvent:
    var e = SpeechEvent(SpeechEventKind.Failed, UtteranceId(id))
    e.error = SpeechError(SpeechErrorKind.Unavailable, message)
    return e


def _reply_error(status: Int) -> String:
    if status == REPLY_TIMEOUT:
        return "SSIP reply: timed out"
    return "SSIP reply: reader disconnected"


def _cell() -> Int:
    """A zeroed Int cell from libc (thread done flags and similar)."""
    return external_call["calloc", Int](1, 8)


# ---- commands and replies ----------------------------------------------------


struct Cmd(Copyable, Movable):
    """One queued backend command. `id` and `text` are used by `CMD_SPEAK` only."""

    var kind: Int
    var id: UInt64
    var text: String
    var options: SpeechOptions

    def __init__(out self, kind: Int, id: UInt64, text: String, options: SpeechOptions):
        self.kind = kind
        self.id = id
        self.text = text
        self.options = options


struct _Reply(Movable):
    var status: Int
    var reply: SsipReply

    def __init__(out self, status: Int, var reply: SsipReply):
        self.status = status
        self.reply = reply^

    def __init__(out self, *, deinit move: Self):
        self.status = move.status
        self.reply = move.reply^


def _no_reply(status: Int) -> _Reply:
    return _Reply(status, SsipReply(0, List[String](), String()))


# ---- per-connection shared state --------------------------------------------


struct ConnIO(Movable):
    """Shared state of one connection. Every field is guarded by the owning hub's mutex."""

    var refs: Int
    var fd: Int32
    var tx_alive: Bool
    var rx_alive: Bool
    var reader_alive: Bool
    var disconnected: Bool
    var shutting_down: Bool
    var acked: Bool
    var ready: Int
    var ready_msg: String
    var pending: Bool
    var pending_id: UInt64
    var cmds: List[Cmd]
    var replies: List[SsipReply]
    var map_msg: List[UInt64]
    var map_id: List[UInt64]

    def __init__(out self, fd: Int32, refs: Int):
        self.refs = refs
        self.fd = fd
        self.tx_alive = True
        self.rx_alive = True
        self.reader_alive = True
        self.disconnected = False
        self.shutting_down = False
        self.acked = False
        self.ready = READY_PENDING
        self.ready_msg = String()
        self.pending = False
        self.pending_id = 0
        self.cmds = List[Cmd]()
        self.replies = List[SsipReply]()
        self.map_msg = List[UInt64]()
        self.map_id = List[UInt64]()

    def __init__(out self, *, deinit move: Self):
        self.refs = move.refs
        self.fd = move.fd
        self.tx_alive = move.tx_alive
        self.rx_alive = move.rx_alive
        self.reader_alive = move.reader_alive
        self.disconnected = move.disconnected
        self.shutting_down = move.shutting_down
        self.acked = move.acked
        self.ready = move.ready
        self.ready_msg = move.ready_msg^
        self.pending = move.pending
        self.pending_id = move.pending_id
        self.cmds = move.cmds^
        self.replies = move.replies^
        self.map_msg = move.map_msg^
        self.map_id = move.map_id^


struct Worker(Movable):
    """A thread and its done cell. The thread stores 1 in `done` (under the hub mutex) before it returns."""

    var handle: ThreadHandle
    var done: Int

    def __init__(out self, var handle: ThreadHandle, done: Int):
        self.handle = handle^
        self.done = done

    def __init__(out self, *, deinit move: Self):
        self.handle = move.handle^
        self.done = move.done

    def id(self) -> Int:
        return self.handle.id()

    def join(deinit self) -> Int:
        """Joins the thread and frees its done cell. Returns the thread's return value."""
        var done = self.done
        var handle = self.handle^
        var r = handle^.join()
        external_call["free", NoneType](done)
        return r.value


struct Connection(Movable):
    """The active (or retired-to-be) connection. `io` is one reference to a `ConnIO` (0 for none)."""

    var io: Int
    var hub: Int
    var writer: Optional[Worker]
    var reader: Optional[Worker]

    def __init__(out self, io: Int, hub: Int, var writer: Optional[Worker], var reader: Optional[Worker]):
        self.io = io
        self.hub = hub
        self.writer = writer^
        self.reader = reader^

    def __init__(out self, *, deinit move: Self):
        self.io = move.io
        self.hub = move.hub
        self.writer = move.writer^
        self.reader = move.reader^


struct Hub(Movable):
    """The shared slot (`ConnSlot`), the event outbox, the voice catalog and the dial configuration."""

    var m: Mutex
    var cv: Condvar
    var active: Optional[Connection]
    var retired: List[Worker]
    var outbox: List[SpeechEvent]
    var voices: List[SpeechVoice]
    var has_endpoint: Bool
    var endpoint: SsipEndpoint
    var reply_timeout_ms: Int
    var spawn_allowed: Bool
    var spawn_done: Bool

    def __init__(out self, var endpoint: SsipEndpoint, has_endpoint: Bool, reply_timeout_ms: Int, spawn_allowed: Bool):
        self.m = Mutex()
        self.cv = Condvar()
        self.active = Optional[Connection]()
        self.retired = List[Worker]()
        self.outbox = List[SpeechEvent]()
        self.voices = List[SpeechVoice]()
        self.has_endpoint = has_endpoint
        self.endpoint = endpoint^
        self.reply_timeout_ms = reply_timeout_ms
        self.spawn_allowed = spawn_allowed
        self.spawn_done = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.active = move.active^
        self.retired = move.retired^
        self.outbox = move.outbox^
        self.voices = move.voices^
        self.has_endpoint = move.has_endpoint
        self.endpoint = move.endpoint^
        self.reply_timeout_ms = move.reply_timeout_ms
        self.spawn_allowed = move.spawn_allowed
        self.spawn_done = move.spawn_done


def _hub(addr: Int) -> Pointer[Hub, MutUntrackedOrigin]:
    return Pointer[Hub, MutUntrackedOrigin](unsafe_from_address=addr)


def _io(addr: Int) -> Pointer[ConnIO, MutUntrackedOrigin]:
    return Pointer[ConnIO, MutUntrackedOrigin](unsafe_from_address=addr)


def new_hub(var endpoint: SsipEndpoint, has_endpoint: Bool, reply_timeout_ms: Int, spawn_allowed: Bool) -> Int:
    var p = unsafe_alloc[Hub](1)
    p.unsafe_write(Hub(endpoint^, has_endpoint, reply_timeout_ms, spawn_allowed))
    return Int(p)


def new_io(fd: Int32, refs: Int) -> Int:
    """A fresh connection state with `refs` references held by the caller."""
    var p = unsafe_alloc[ConnIO](1)
    p.unsafe_write(ConnIO(fd, refs))
    return Int(p)


def _io_free(addr: Int):
    var p = _io(addr)
    var fd = p[].fd
    p.unsafe_deinit_pointee()
    p.unsafe_free()
    close_fd(fd)


def _io_release_locked(addr: Int):
    """Drops one reference. The last one frees the state and closes the fd. Hub mutex must be held."""
    var p = _io(addr)
    p[].refs -= 1
    if p[].refs == 0:
        _io_free(addr)


def io_retain(hub: Int, io: Int) -> Int:
    """Takes one more reference (a test handle that must outlive its Connection). Returns `io`."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].refs += 1
    h[].m.unlock()
    return io


def io_release(hub: Int, io: Int):
    var h = _hub(hub)
    h[].m.lock()
    _io_release_locked(io)
    h[].m.unlock()


def conn_release(hub: Int, var conn: Connection):
    """Drops a Connection that is not in the slot (detached, or never installed). Its tx is closed."""
    var h = _hub(hub)
    var io = conn.io
    h[].m.lock()
    _io(io)[].tx_alive = False
    h[].cv.notify_all()
    _io_release_locked(io)
    h[].m.unlock()


# ---- retirement ------------------------------------------------------------


def _conn_on_thread_locked(c: Connection, cur: Int) -> Bool:
    if c.writer:
        if c.writer.value().id() == cur:
            return True
    if c.reader:
        if c.reader.value().id() == cur:
            return True
    return False


def _on_worker_locked(h: Pointer[Hub, MutUntrackedOrigin], cur: Int) -> Bool:
    """True when the calling thread is a writer or reader of the active connection, or a retired worker."""
    if h[].active:
        if _conn_on_thread_locked(h[].active.value(), cur):
            return True
    for i in range(len(h[].retired)):
        if h[].retired[i].id() == cur:
            return True
    return False


def _retire_conn_locked(h: Pointer[Hub, MutUntrackedOrigin], mut c: Connection):
    """Moves the writer then the reader of `c` into the retired list. Hub mutex must be held."""
    if c.writer:
        var w = c.writer.take()
        h[].retired.append(w^)
    if c.reader:
        var r = c.reader.take()
        h[].retired.append(r^)


def _take_joinable_locked(h: Pointer[Hub, MutUntrackedOrigin], cur: Int) -> List[Worker]:
    """Rust `take_joinable`. Outside a worker: all retired handles. On a worker: only the finished
    handles that are not the caller. Hub mutex must be held."""
    var out = List[Worker]()
    if not _on_worker_locked(h, cur):
        while len(h[].retired) > 0:
            out.append(h[].retired.pop(0))
        return out^
    var kept = List[Worker]()
    while len(h[].retired) > 0:
        var w = h[].retired.pop(0)
        if w.id() != cur and read_int(w.done) != 0:
            out.append(w^)
        else:
            kept.append(w^)
    h[].retired = kept^
    return out^


def _join_one(var w: Worker):
    """Joins `w` unless it is the calling thread (a thread cannot join itself; the handle is dropped)."""
    if w.id() != current_id():
        _ = w^.join()


def _join_all(var handles: List[Worker]):
    while len(handles) > 0:
        _join_one(handles.pop(0))


# ---- connection lifecycle ----------------------------------------------------


def detach_conn(hub: Int, io: Int) -> Optional[Connection]:
    """Marks `io` disconnected. If it is the active connection, removes it from the slot and retires its
    handles (so the caller can tear it down unlocked). Rust `detach_conn` with `Arc::ptr_eq`."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].disconnected = True
    h[].cv.notify_all()
    var out = Optional[Connection]()
    var same = False
    if h[].active:
        same = h[].active.value().io == io
    if same:
        var c = h[].active.take()
        _retire_conn_locked(h, c)
        out = Optional[Connection](c^)
    h[].m.unlock()
    return out^


def take_detached(var o: Optional[Connection]) -> Connection:
    """The connection `detach_conn` removed, or an empty one (io 0) when it removed none."""
    if o:
        return o.take()
    return Connection(0, 0, Optional[Worker](), Optional[Worker]())


def try_send_on_slot(hub: Int, var cmd: Cmd) -> String:
    """Queues `cmd` on the active connection if it is live. Returns "" on success, else the reason.
    A dead receiver flips `disconnected`, as Rust's failed `Sender::send` does."""
    var h = _hub(hub)
    h[].m.lock()
    var io = 0
    if h[].active:
        io = h[].active.value().io
    if io == 0 or _io(io)[].disconnected:
        h[].m.unlock()
        return "speech-dispatcher disconnected"
    if not _io(io)[].rx_alive:
        _io(io)[].disconnected = True
        h[].cv.notify_all()
        h[].m.unlock()
        return "speech-dispatcher worker stopped"
    _io(io)[].cmds.append(cmd^)
    h[].cv.notify_all()
    h[].m.unlock()
    return ""


def _disconnect(hub: Int, io: Int, fd: Int32):
    """Rust `disconnect`: mark, shut the socket (wakes the reader), detach from the slot, release the tx."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].disconnected = True
    h[].cv.notify_all()
    h[].m.unlock()
    shutdown_fd(fd)
    var removed = detach_conn(hub, io)
    if removed:
        var c = removed.take()
        conn_release(hub, c^)


def _drain_buffered(hub: Int, io: Int):
    """Rust `drain_buffered`: queued speaks fail, a queued shutdown is acknowledged, the rest are dropped."""
    var h = _hub(hub)
    h[].m.lock()
    while len(_io(io)[].cmds) > 0:
        var c = _io(io)[].cmds.pop(0)
        if c.kind == CMD_SPEAK:
            h[].outbox.append(_failed_event(c.id, "speech-dispatcher connection reset after timeout"))
        elif c.kind == CMD_SHUTDOWN:
            _io(io)[].acked = True
    h[].cv.notify_all()
    h[].m.unlock()


def teardown(hub: Int, var dead: Connection):
    """Rust `teardown_connection`, unlocked: close the tx, shut the socket, join the writer then the
    reader (skipping the caller), and drop the connection's reference."""
    var h = _hub(hub)
    var io = dead.io
    h[].m.lock()
    _io(io)[].tx_alive = False
    h[].cv.notify_all()
    h[].m.unlock()
    shutdown_fd(_io(io)[].fd)
    if dead.writer:
        var w = dead.writer.take()
        _join_one(w^)
    if dead.reader:
        var r = dead.reader.take()
        _join_one(r^)
    io_release(hub, io)


# ---- spawning ------------------------------------------------------------------


def _spawn_reader(hub: Int, io: Int) raises -> Worker:
    var done = _cell()
    var h = hub
    var i = io
    var d = done

    def job() raises {var h, var i, var d} -> Int:
        return reader_body(h, i, d)

    var handle = spawn_job(job)
    return Worker(handle^, done)


def _spawn_writer(hub: Int, io: Int, timeout_ms: Int) raises -> Worker:
    var done = _cell()
    var h = hub
    var i = io
    var d = done
    var t = timeout_ms

    def job() raises {var h, var i, var d, var t} -> Int:
        return writer_body(h, i, d, t)

    var handle = spawn_job(job)
    return Worker(handle^, done)


def _try_spawn_reader(hub: Int, io: Int) -> Optional[Worker]:
    try:
        return Optional[Worker](_spawn_reader(hub, io))
    except:
        return None


def _try_spawn_writer(hub: Int, io: Int, timeout_ms: Int) -> Optional[Worker]:
    try:
        return Optional[Worker](_spawn_writer(hub, io, timeout_ms))
    except:
        return None


def new_done_cell() -> Int:
    return _cell()


def mark_done(hub: Int, done: Int):
    """Sets a done cell under the hub mutex (for workers spawned by callers, such as tests)."""
    var h = _hub(hub)
    h[].m.lock()
    write_int(done, 1)
    h[].cv.notify_all()
    h[].m.unlock()


def worker_from(var handle: ThreadHandle, done: Int) -> Worker:
    return Worker(handle^, done)


# ---- connect -------------------------------------------------------------------


def _connect(hub: Int) -> Optional[SpeechError]:
    """Dials, starts the reader and writer, waits for the handshake, and installs the connection."""
    var h = _hub(hub)
    h[].m.lock()
    var has_ep = h[].has_endpoint
    var ep = h[].endpoint.copy()
    var timeout = h[].reply_timeout_ms
    var want_spawn = False
    if ep.is_unix and h[].spawn_allowed and not h[].spawn_done:
        h[].spawn_done = True
        want_spawn = True
    h[].m.unlock()
    if not has_ep:
        return SpeechError(SpeechErrorKind.Unavailable, "no speech-dispatcher socket path found")
    var fd = dial(ep, want_spawn)
    if fd < 0:
        return SpeechError(SpeechErrorKind.Unavailable, "speech-dispatcher is not running or installed")

    # One reference each for the Connection, the reader and the writer.
    var io = new_io(fd, 3)
    var reader = _try_spawn_reader(hub, io)
    if not reader:
        io_release(hub, io)
        io_release(hub, io)
        io_release(hub, io)
        return SpeechError(SpeechErrorKind.Unavailable, "spawn SSIP reader failed")
    var writer = _try_spawn_writer(hub, io, timeout)
    if not writer:
        var half = Connection(io, hub, Optional[Worker](), reader^)
        teardown(hub, half^)
        io_release(hub, io)
        return SpeechError(SpeechErrorKind.Unavailable, "spawn SSIP writer failed")
    var conn = Connection(io, hub, writer^, reader^)

    # The handshake gets the reply timeout plus a little slack, so one stalled command reports itself.
    var budget_ns = (timeout + READY_EXTRA_MS) * 1_000_000
    var start = perf_counter_ns()
    h[].m.lock()
    while _io(io)[].ready == READY_PENDING:
        var elapsed = Int(perf_counter_ns() - start)
        if elapsed >= budget_ns:
            break
        _ = h[].cv.wait_timeout(h[].m, budget_ns - elapsed)
    var ready = _io(io)[].ready
    var msg = _io(io)[].ready_msg.copy()
    h[].m.unlock()

    if ready != READY_OK:
        teardown(hub, conn^)
        if ready == READY_FAILED:
            return SpeechError(SpeechErrorKind.Unavailable, msg)
        return SpeechError(SpeechErrorKind.Unavailable, "speech-dispatcher handshake timed out")

    # Install. A live connection that another caller already installed wins; the new one is retired.
    h[].m.lock()
    var me = current_id()
    var on_worker = _on_worker_locked(h, me)
    var retired = _take_joinable_locked(h, me)
    var keep_existing = False
    if h[].active:
        keep_existing = not _io(h[].active.value().io)[].disconnected
    var obsolete = Optional[Connection]()
    if keep_existing:
        obsolete = Optional[Connection](conn^)
    else:
        if h[].active:
            obsolete = Optional[Connection](h[].active.take())
        h[].active = Optional[Connection](conn^)
    if on_worker:
        if obsolete:
            var oc = obsolete.take()
            _retire_conn_locked(h, oc)
            obsolete = Optional[Connection](oc^)
    h[].m.unlock()
    _join_all(retired^)
    if obsolete:
        var dead = obsolete.take()
        teardown(hub, dead^)
    return None


def ensure_connected(hub: Int) -> Optional[SpeechError]:
    """Rust `ensure_connected`: joins retired handles, returns at once when a live connection exists,
    otherwise tears down the dead one and dials."""
    var h = _hub(hub)
    var me = current_id()
    while True:
        h[].m.lock()
        var on_worker = _on_worker_locked(h, me)
        var retired = _take_joinable_locked(h, me)
        var live = False
        if h[].active:
            live = not _io(h[].active.value().io)[].disconnected
        var dead = Optional[Connection]()
        if not live:
            if h[].active:
                dead = Optional[Connection](h[].active.take())
            if on_worker:
                if dead:
                    var dc = dead.take()
                    _retire_conn_locked(h, dc)
                    dead = Optional[Connection](dc^)
        h[].m.unlock()
        _join_all(retired^)
        if live:
            return None
        if not dead:
            break
        var d = dead.take()
        teardown(hub, d^)
    return _connect(hub)


def send_cmd(hub: Int, cmd: Cmd) -> Optional[SpeechError]:
    """Rust `send_cmd`: connects, then queues. One retry if the connection went away in between."""
    for attempt in range(2):
        var e = ensure_connected(hub)
        if e:
            return e
        var err = try_send_on_slot(hub, cmd.copy())
        if err.byte_length() == 0:
            return None
        if attempt == 1:
            return SpeechError(SpeechErrorKind.Unavailable, err)
    return SpeechError(SpeechErrorKind.Unavailable, "speech-dispatcher disconnected")


def stop_hub(hub: Int):
    """Rust `stop`: queues CANCEL if a live connection is active. Never connects."""
    var h = _hub(hub)
    h[].m.lock()
    var io = 0
    if h[].active:
        io = h[].active.value().io
    if io != 0 and not _io(io)[].disconnected and _io(io)[].rx_alive:
        _io(io)[].cmds.append(Cmd(CMD_STOP, 0, String(), SpeechOptions()))
        h[].cv.notify_all()
    h[].m.unlock()


def shutdown_hub(hub: Int):
    """Rust `shutdown`: queues SHUTDOWN, waits up to SHUTDOWN_ACK_TIMEOUT_MS for the ack (not when the
    caller is the writer), tears the connection down, then joins every retired handle."""
    var h = _hub(hub)
    var me = current_id()
    h[].m.lock()
    var on_worker = _on_worker_locked(h, me)
    var retired = _take_joinable_locked(h, me)
    var taken = Optional[Connection]()
    if h[].active:
        taken = Optional[Connection](h[].active.take())
    var wait_ack = False
    var on_writer = False
    if taken:
        var c = taken.take()
        var io = c.io
        if c.writer:
            on_writer = c.writer.value().id() == me
        _io(io)[].shutting_down = True
        if not _io(io)[].disconnected and _io(io)[].rx_alive:
            _io(io)[].cmds.append(Cmd(CMD_SHUTDOWN, 0, String(), SpeechOptions()))
            wait_ack = True
        h[].cv.notify_all()
        if on_worker:
            _retire_conn_locked(h, c)
        taken = Optional[Connection](c^)
    h[].m.unlock()
    if taken:
        var c = taken.take()
        var io = c.io
        if wait_ack and not on_writer:
            var budget_ns = SHUTDOWN_ACK_TIMEOUT_MS * 1_000_000
            var start = perf_counter_ns()
            h[].m.lock()
            while not _io(io)[].acked:
                var elapsed = Int(perf_counter_ns() - start)
                if elapsed >= budget_ns:
                    break
                _ = h[].cv.wait_timeout(h[].m, budget_ns - elapsed)
            h[].m.unlock()
        teardown(hub, c^)
    _join_all(retired^)


def destroy_hub(hub: Int):
    """Final teardown for the owning backend: stops any connection, joins every worker, frees the hub."""
    var h = _hub(hub)
    var me = current_id()
    h[].m.lock()
    var taken = Optional[Connection]()
    if h[].active:
        taken = Optional[Connection](h[].active.take())
    if taken:
        var c = taken.take()
        _io(c.io)[].shutting_down = True
        taken = Optional[Connection](c^)
    var retired = _take_joinable_locked(h, me)
    h[].m.unlock()
    if taken:
        var c = taken.take()
        teardown(hub, c^)
    _join_all(retired^)
    var p = _hub(hub)
    p.unsafe_deinit_pointee()
    p.unsafe_free()


def drain_outbox(hub: Int, mut outbox: List[SpeechEvent]):
    var h = _hub(hub)
    h[].m.lock()
    while len(h[].outbox) > 0:
        outbox.append(h[].outbox.pop(0))
    h[].m.unlock()


def has_conn(hub: Int) -> Bool:
    var h = _hub(hub)
    h[].m.lock()
    var out = False
    if h[].active:
        out = True
    h[].m.unlock()
    return out


def voices_copy(hub: Int) -> List[SpeechVoice]:
    var h = _hub(hub)
    h[].m.lock()
    var out = h[].voices.copy()
    h[].m.unlock()
    return out^


# ---- reader thread -----------------------------------------------------------


def _bind_locked(io: Pointer[ConnIO, MutUntrackedOrigin], msg: UInt64, id: UInt64):
    for i in range(len(io[].map_msg)):
        if io[].map_msg[i] == msg:
            io[].map_id[i] = id
            return
    io[].map_msg.append(msg)
    io[].map_id.append(id)


def _lookup_locked(io: Pointer[ConnIO, MutUntrackedOrigin], msg: UInt64) -> Optional[UInt64]:
    for i in range(len(io[].map_msg)):
        if io[].map_msg[i] == msg:
            return Optional[UInt64](io[].map_id[i])
    return None


def _unmap_locked(io: Pointer[ConnIO, MutUntrackedOrigin], msg: UInt64) -> Optional[UInt64]:
    for i in range(len(io[].map_msg)):
        if io[].map_msg[i] == msg:
            var id = io[].map_id[i]
            _ = io[].map_msg.pop(i)
            _ = io[].map_id.pop(i)
            return Optional[UInt64](id)
    return None


def _dispatch_locked(h: Pointer[Hub, MutUntrackedOrigin], io: Pointer[ConnIO, MutUntrackedOrigin], code: Int, msg_id: UInt64, mark: String):
    """Rust `dispatch_event`: 702 and 703 remove the mapping, the rest look it up."""
    if code == 702 or code == 703:
        var done = _unmap_locked(io, msg_id)
        if done:
            var kind = SpeechEventKind.Finished if code == 702 else SpeechEventKind.Cancelled
            h[].outbox.append(SpeechEvent(kind, UtteranceId(done.value())))
        return
    var found = _lookup_locked(io, msg_id)
    if not found:
        return
    var id = found.value()
    if code == 701:
        h[].outbox.append(SpeechEvent(SpeechEventKind.Started, UtteranceId(id)))
    elif code == 700:
        var r = parse_word_mark(mark)
        if r:
            var e = SpeechEvent(SpeechEventKind.Word, UtteranceId(id))
            e.start = r.value()[0]
            e.end = r.value()[1]
            h[].outbox.append(e)
    elif code == 704:
        h[].outbox.append(SpeechEvent(SpeechEventKind.Paused, UtteranceId(id)))
    elif code == 705:
        h[].outbox.append(SpeechEvent(SpeechEventKind.Resumed, UtteranceId(id)))


def _on_reply(hub: Int, io: Int, var reply: SsipReply):
    """Binds `225-<msg_id>` to the pending utterance before the reply reaches the writer, then queues it."""
    var h = _hub(hub)
    var p = _io(io)
    h[].m.lock()
    if reply.code == 225 and p[].pending:
        if len(reply.lines) > 0:
            var parsed = parse_msg_id(reply.lines[0])
            if parsed:
                _bind_locked(p, parsed.value(), p[].pending_id)
                p[].pending = False
    p[].replies.append(reply^)
    h[].cv.notify_all()
    h[].m.unlock()


def _on_event(hub: Int, io: Int, ev: SsipEvent):
    var h = _hub(hub)
    h[].m.lock()
    _dispatch_locked(h, _io(io), ev.code, ev.msg_id, ev.mark)
    h[].m.unlock()


def _reader_exit(hub: Int, io: Int, done: Int):
    """Rust `reader_loop` after EOF: mark disconnected, and unless shutting down fail every utterance
    still waiting for an event. Releases the reader's reference last."""
    var h = _hub(hub)
    var p = _io(io)
    h[].m.lock()
    p[].disconnected = True
    if not p[].shutting_down:
        var abandoned = List[UInt64]()
        for i in range(len(p[].map_id)):
            abandoned.append(p[].map_id[i])
        p[].map_msg.clear()
        p[].map_id.clear()
        if p[].pending:
            var seen = False
            for i in range(len(abandoned)):
                if abandoned[i] == p[].pending_id:
                    seen = True
            if not seen:
                abandoned.append(p[].pending_id)
        p[].pending = False
        for i in range(len(abandoned)):
            h[].outbox.append(_failed_event(abandoned[i], "speech-dispatcher connection closed unexpectedly"))
    p[].reader_alive = False
    write_int(done, 1)
    h[].cv.notify_all()
    _io_release_locked(io)
    h[].m.unlock()


def reader_body(hub: Int, io: Int, done: Int) -> Int:
    var fd = _io(io)[].fd
    var parser = SsipParser()
    var rbuf = List[UInt8]()
    var chunk = List[UInt8](length=RECV_CHUNK, fill=0)
    while True:
        var n = recv_into(fd, chunk)
        if n <= 0:
            break
        for i in range(n):
            rbuf.append(chunk[i])
        while True:
            var end = -1
            for i in range(len(rbuf)):
                if rbuf[i] == 10:
                    end = i + 1
                    break
            if end < 0:
                break
            var line = line_string(rbuf, end)
            var rest = List[UInt8](capacity=len(rbuf) - end)
            for j in range(end, len(rbuf)):
                rest.append(rbuf[j])
            rbuf = rest^
            var msg = parser.feed_line(line)
            if not msg:
                continue
            var m = msg.value().copy()
            if m.is_reply:
                _on_reply(hub, io, m.reply.copy())
            else:
                _on_event(hub, io, m.event.copy())
    _reader_exit(hub, io, done)
    return 0


# ---- writer thread -----------------------------------------------------------


struct _Defaults(Movable):
    """Rust `VoiceDefaults`. An empty string means None."""

    var voice: String
    var language: String
    var overridden: Bool

    def __init__(out self):
        self.voice = String()
        self.language = String()
        self.overridden = False

    def __init__(out self, *, deinit move: Self):
        self.voice = move.voice^
        self.language = move.language^
        self.overridden = move.overridden


struct _Out(Movable):
    var kind: Int
    var msg: String

    def __init__(out self, kind: Int, var msg: String):
        self.kind = kind
        self.msg = msg^

    def __init__(out self, *, deinit move: Self):
        self.kind = move.kind
        self.msg = move.msg^


def _send_line(hub: Int, io: Int, fd: Int32, timeout_ms: Int, line: String) -> _Reply:
    if not send_text(fd, line + "\r\n"):
        return _no_reply(REPLY_CLOSED)
    return _await_reply(hub, io, timeout_ms)


def _await_reply(hub: Int, io: Int, timeout_ms: Int) -> _Reply:
    """Waits for the next queued reply. A reply that arrived before the reader closed still wins."""
    var h = _hub(hub)
    var p = _io(io)
    var start = perf_counter_ns()
    h[].m.lock()
    while True:
        if len(p[].replies) > 0:
            var r = p[].replies.pop(0)
            h[].m.unlock()
            return _Reply(REPLY_OK, r^)
        if not p[].reader_alive:
            h[].m.unlock()
            return _no_reply(REPLY_CLOSED)
        var remaining = timeout_ms * 1_000_000 - Int(perf_counter_ns() - start)
        if remaining <= 0:
            h[].m.unlock()
            return _no_reply(REPLY_TIMEOUT)
        _ = h[].cv.wait_timeout(h[].m, remaining)


def _next_cmd(hub: Int, io: Int) -> Optional[Cmd]:
    """Blocks for the next command. None once the tx is closed and the queue is empty."""
    var h = _hub(hub)
    var p = _io(io)
    h[].m.lock()
    while len(p[].cmds) == 0 and p[].tx_alive:
        h[].cv.wait(h[].m)
    if len(p[].cmds) > 0:
        var c = p[].cmds.pop(0)
        h[].m.unlock()
        return Optional[Cmd](c^)
    h[].m.unlock()
    return None


def _handshake(hub: Int, io: Int, fd: Int32, timeout_ms: Int, mut defaults: _Defaults, mut ssml: Bool) -> String:
    """Client name, notifications, SSML mode, voice list. Returns "" on success, else the error text."""
    var r1 = _send_line(hub, io, fd, timeout_ms, "SET SELF CLIENT_NAME rune:speech:main")
    if r1.status != REPLY_OK:
        return _reply_error(r1.status)
    if not r1.reply.is_ok():
        return "SSIP CLIENT_NAME failed: " + r1.reply.message
    var r2 = _send_line(hub, io, fd, timeout_ms, "SET SELF NOTIFICATION ALL ON")
    if r2.status != REPLY_OK:
        return _reply_error(r2.status)
    if not r2.reply.is_ok():
        return "SSIP NOTIFICATION ALL ON rejected: " + r2.reply.message
    var r3 = _send_line(hub, io, fd, timeout_ms, "SET SELF SSML_MODE ON")
    if r3.status != REPLY_OK:
        return _reply_error(r3.status)
    ssml = r3.reply.is_ok()
    var r4 = _send_line(hub, io, fd, timeout_ms, "LIST SYNTHESIS_VOICES")
    if r4.status != REPLY_OK:
        return _reply_error(r4.status)
    if r4.reply.is_ok():
        var parsed = parse_voice_list(r4.reply.lines)
        if len(parsed) > 0:
            defaults.voice = parsed[0].id.copy()
            defaults.language = parsed[0].language.copy()
        var h = _hub(hub)
        h[].m.lock()
        h[].voices = parsed^
        h[].m.unlock()
    return ""


def _exec_speak(
    hub: Int,
    io: Int,
    fd: Int32,
    timeout_ms: Int,
    mut armed: Bool,
    mut defaults: _Defaults,
    ssml: Bool,
    id: UInt64,
    text: String,
    options: SpeechOptions,
) -> _Out:
    """Rust `exec_speak`: parameters, then SPEAK, then the data, then the queued reply. `armed` is set
    once the pending id is published, so a later failure can tell whether this utterance was queued."""
    var rr = _send_line(hub, io, fd, timeout_ms, "SET SELF RATE " + String(map_rate(Float64(options.rate))))
    if rr.status != REPLY_OK:
        return _Out(OUT_TRANSPORT, _reply_error(rr.status))
    var rp = _send_line(hub, io, fd, timeout_ms, "SET SELF PITCH " + String(map_pitch(Float64(options.pitch))))
    if rp.status != REPLY_OK:
        return _Out(OUT_TRANSPORT, _reply_error(rp.status))
    var rv = _send_line(hub, io, fd, timeout_ms, "SET SELF VOLUME " + String(map_volume(Float64(options.volume))))
    if rv.status != REPLY_OK:
        return _Out(OUT_TRANSPORT, _reply_error(rv.status))

    if options.has_voice:
        var clean = sanitize_command_arg(options.voice)
        if clean.byte_length() > 0:
            var r = _send_line(hub, io, fd, timeout_ms, "SET SELF SYNTHESIS_VOICE " + clean)
            if r.status != REPLY_OK:
                return _Out(OUT_TRANSPORT, _reply_error(r.status))
            if r.reply.is_ok():
                defaults.overridden = True
    elif options.has_language:
        var clean = sanitize_command_arg(options.language)
        if clean.byte_length() > 0:
            var r = _send_line(hub, io, fd, timeout_ms, "SET SELF LANGUAGE " + clean)
            if r.status != REPLY_OK:
                return _Out(OUT_TRANSPORT, _reply_error(r.status))
            if r.reply.is_ok():
                defaults.overridden = True
    elif defaults.overridden:
        if defaults.language.byte_length() > 0:
            var clean = sanitize_command_arg(defaults.language)
            if clean.byte_length() > 0:
                var r = _send_line(hub, io, fd, timeout_ms, "SET SELF LANGUAGE " + clean)
                if r.status != REPLY_OK:
                    return _Out(OUT_TRANSPORT, _reply_error(r.status))
        if defaults.voice.byte_length() > 0:
            var clean = sanitize_command_arg(defaults.voice)
            if clean.byte_length() > 0:
                var r = _send_line(hub, io, fd, timeout_ms, "SET SELF SYNTHESIS_VOICE " + clean)
                if r.status != REPLY_OK:
                    return _Out(OUT_TRANSPORT, _reply_error(r.status))
        else:
            var r = _send_line(hub, io, fd, timeout_ms, "SET SELF VOICE MALE1")
            if r.status != REPLY_OK:
                return _Out(OUT_TRANSPORT, _reply_error(r.status))
        defaults.overridden = False

    var rs = _send_line(hub, io, fd, timeout_ms, "SPEAK")
    if rs.status != REPLY_OK:
        return _Out(OUT_TRANSPORT, _reply_error(rs.status))
    if not rs.reply.is_ok():
        return _Out(OUT_REJECTED, "SSIP SPEAK rejected: " + rs.reply.message)

    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].pending = True
    _io(io)[].pending_id = id
    h[].m.unlock()
    armed = True

    var body = build_ssml_with_marks(text) if ssml else text
    if not send_all(fd, to_bytes(dot_stuff_payload(body))):
        return _Out(OUT_TRANSPORT, "SSIP data write failed")
    var queued = _await_reply(hub, io, timeout_ms)
    if queued.status != REPLY_OK:
        return _Out(OUT_TRANSPORT, _reply_error(queued.status))
    if not queued.reply.is_ok():
        return _Out(OUT_REJECTED, "SSIP SPEAK failed: " + queued.reply.message)
    return _Out(OUT_OK, String())


def _take_pending_is(hub: Int, io: Int, id: UInt64) -> Bool:
    """Rust `pending_id.take() == Some(id)`: clears the pending id and reports whether it was `id`."""
    var h = _hub(hub)
    h[].m.lock()
    var p = _io(io)
    var was = p[].pending and p[].pending_id == id
    p[].pending = False
    h[].m.unlock()
    return was


def _push_failed(hub: Int, id: UInt64, msg: String):
    var h = _hub(hub)
    h[].m.lock()
    h[].outbox.append(_failed_event(id, msg))
    h[].m.unlock()


def _ack(hub: Int, io: Int):
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].acked = True
    h[].cv.notify_all()
    h[].m.unlock()


def _command_loop(hub: Int, io: Int, fd: Int32, timeout_ms: Int, mut defaults: _Defaults, ssml: Bool):
    """Rust `writer_loop` after the handshake. Exits on a transport failure, a shutdown, or a closed tx."""
    while True:
        var next = _next_cmd(hub, io)
        if not next:
            break
        var c = next.take()
        if c.kind == CMD_SPEAK:
            var armed = False
            var out = _exec_speak(hub, io, fd, timeout_ms, armed, defaults, ssml, c.id, c.text, c.options)
            if out.kind != OUT_OK:
                var still_pending = _take_pending_is(hub, io, c.id)
                var report = (not armed) or still_pending
                if out.kind == OUT_TRANSPORT:
                    _disconnect(hub, io, fd)
                    if report:
                        _push_failed(hub, c.id, out.msg)
                    _drain_buffered(hub, io)
                    break
                if report:
                    _push_failed(hub, c.id, out.msg)
        elif c.kind == CMD_PAUSE or c.kind == CMD_RESUME or c.kind == CMD_STOP:
            var line = "PAUSE SELF"
            if c.kind == CMD_RESUME:
                line = "RESUME SELF"
            elif c.kind == CMD_STOP:
                line = "CANCEL SELF"
            var r = _send_line(hub, io, fd, timeout_ms, line)
            if r.status != REPLY_OK:
                _disconnect(hub, io, fd)
                _drain_buffered(hub, io)
                break
        elif c.kind == CMD_REFRESH:
            var r = _send_line(hub, io, fd, timeout_ms, "LIST SYNTHESIS_VOICES")
            if r.status != REPLY_OK:
                _disconnect(hub, io, fd)
                _drain_buffered(hub, io)
                break
            if r.reply.is_ok():
                var parsed = parse_voice_list(r.reply.lines)
                var h = _hub(hub)
                h[].m.lock()
                h[].voices = parsed^
                h[].outbox.append(SpeechEvent(SpeechEventKind.VoicesChanged, UtteranceId(0)))
                h[].m.unlock()
        elif c.kind == CMD_SHUTDOWN:
            var r = _send_line(hub, io, fd, timeout_ms, "CANCEL SELF")
            if r.status == REPLY_OK:
                _ = _send_line(hub, io, fd, timeout_ms, "QUIT")
            _ack(hub, io)
            break


def _writer_exit(hub: Int, io: Int, done: Int):
    """Closes the receiver, marks the worker finished, releases the writer's reference."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].rx_alive = False
    write_int(done, 1)
    h[].cv.notify_all()
    _io_release_locked(io)
    h[].m.unlock()


def writer_body(hub: Int, io: Int, done: Int, timeout_ms: Int) -> Int:
    var fd = _io(io)[].fd
    var defaults = _Defaults()
    var ssml = False
    var err = _handshake(hub, io, fd, timeout_ms, defaults, ssml)
    var h = _hub(hub)
    h[].m.lock()
    if err.byte_length() == 0:
        _io(io)[].ready = READY_OK
        h[].cv.notify_all()
        h[].m.unlock()
        _command_loop(hub, io, fd, timeout_ms, defaults, ssml)
    else:
        _io(io)[].disconnected = True
        _io(io)[].ready = READY_FAILED
        _io(io)[].ready_msg = err^
        h[].cv.notify_all()
        h[].m.unlock()
        shutdown_fd(fd)
    _writer_exit(hub, io, done)
    return 0


# ---- test-facing helpers ------------------------------------------------------
#
# Used by tests/test_linux_ssip.mojo to drive the slot, the retirement list and the receiver directly,
# the way the Rust unit tests do. Nothing in the backend calls these.


def set_disconnected(hub: Int, io: Int):
    """Sets the disconnected flag under the hub mutex (what a reader EOF does)."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].disconnected = True
    h[].cv.notify_all()
    h[].m.unlock()


def io_is_disconnected(hub: Int, io: Int) -> Bool:
    var h = _hub(hub)
    h[].m.lock()
    var out = _io(io)[].disconnected
    h[].m.unlock()
    return out


def new_test_connection(hub: Int) -> Connection:
    """A Connection with no threads and no socket, holding one reference. Its receiver is `io_retain`ed."""
    return Connection(new_io(-1, 1), hub, Optional[Worker](), Optional[Worker]())


def install_active(hub: Int, var conn: Connection):
    """Puts `conn` in the slot. Any previous active connection is released."""
    var h = _hub(hub)
    h[].m.lock()
    var old = Optional[Connection]()
    if h[].active:
        old = Optional[Connection](h[].active.take())
    h[].active = Optional[Connection](conn^)
    h[].m.unlock()
    if old:
        var o = old.take()
        conn_release(hub, o^)


def active_io(hub: Int) -> Int:
    """The io of the active connection, or 0 when the slot is empty."""
    var h = _hub(hub)
    h[].m.lock()
    var out = 0
    if h[].active:
        out = h[].active.value().io
    h[].m.unlock()
    return out


def set_conn_writer_reader(mut conn: Connection, var writer: Worker, var reader: Worker):
    conn.writer = Optional[Worker](writer^)
    conn.reader = Optional[Worker](reader^)


def push_retired(hub: Int, var w: Worker):
    var h = _hub(hub)
    h[].m.lock()
    h[].retired.append(w^)
    h[].m.unlock()


def retired_ids(hub: Int) -> List[Int]:
    var h = _hub(hub)
    h[].m.lock()
    var out = List[Int]()
    for i in range(len(h[].retired)):
        out.append(h[].retired[i].id())
    h[].m.unlock()
    return out^


def take_joinable_hub(hub: Int) -> List[Int]:
    """`take_joinable` as the calling thread sees it. Returns the ids it took and joins them."""
    var h = _hub(hub)
    h[].m.lock()
    var got = _take_joinable_locked(h, current_id())
    h[].m.unlock()
    var ids = List[Int]()
    for i in range(len(got)):
        ids.append(got[i].id())
    _join_all(got^)
    return ids^


def done_is_set(hub: Int, done: Int) -> Bool:
    var h = _hub(hub)
    h[].m.lock()
    var out = read_int(done) != 0
    h[].m.unlock()
    return out


def cmd_rx_try_recv(hub: Int, io: Int) -> Tuple[Int, Optional[Cmd]]:
    """Rust `try_recv` on the receiver of `io`: RX_OK with a command, RX_EMPTY, or RX_DISCONNECTED."""
    var h = _hub(hub)
    h[].m.lock()
    var p = _io(io)
    if len(p[].cmds) > 0:
        var c = p[].cmds.pop(0)
        h[].m.unlock()
        return (RX_OK, Optional[Cmd](c^))
    var status = RX_DISCONNECTED if not p[].tx_alive else RX_EMPTY
    h[].m.unlock()
    return (status, None)


def cmd_rx_drop(hub: Int, io: Int):
    """Drops the receiver: later sends see a stopped worker. Releases the receiver's reference."""
    var h = _hub(hub)
    h[].m.lock()
    _io(io)[].rx_alive = False
    h[].cv.notify_all()
    _io_release_locked(io)
    h[].m.unlock()
