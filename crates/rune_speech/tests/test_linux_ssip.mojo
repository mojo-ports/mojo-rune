# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/ssip_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SSIP codec tests (5), black-box `LinuxBackend` tests against an in-process mock daemon (11), and the
threaded-slot tests (6) that drive `ConnSlot`, `detach_conn`, retired join handles and reentrant workers.

The black-box tests start a mock speech-dispatcher on a real socket (Unix or TCP loopback), drive `Speech`
over it, and check only what the app can see (events, errors, what the daemon received). The mock runs on
a `rune_thread` job. Its stalls wait on a `Condvar` that the test releases, and every wait is bounded, so
it never hangs. Each test stops the mock and joins it before it returns.

The threaded-slot tests use the hooks in linux/conn.mojo on the same heap hub the backend uses. Their
workers are `rune_thread` jobs. Checks inside a worker raise, and the test reads the result through a flag
or the join. None of them relies on unwinding (the Rust `catch_unwind` cases are not ported).
"""

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.time import perf_counter_ns
from rune_speech.lib import Speech
from rune_speech.linux.conn import (
    CMD_PAUSE,
    CMD_RESUME,
    CMD_SHUTDOWN,
    CMD_SPEAK,
    RX_DISCONNECTED,
    RX_EMPTY,
    RX_OK,
    Cmd,
    Connection,
    Worker,
    active_io,
    cmd_rx_drop,
    cmd_rx_try_recv,
    conn_release,
    destroy_hub,
    detach_conn,
    take_detached,
    done_is_set,
    ensure_connected,
    install_active,
    io_is_disconnected,
    io_release,
    io_retain,
    mark_done,
    new_done_cell,
    new_hub,
    new_test_connection,
    push_retired,
    retired_ids,
    set_conn_writer_reader,
    set_disconnected,
    shutdown_hub,
    take_joinable_hub,
    try_send_on_slot,
    worker_from,
)
from rune_speech.linux.mod import LinuxBackend
from rune_speech.linux.sock import (
    POLLIN,
    accept_conn,
    close_fd,
    listen_tcp,
    listen_unix,
    poll_fd,
    recv_into,
    send_text,
    unlink_path,
)
from rune_speech.linux.ssip import (
    MAX_SSML_MARKS,
    SsipEndpoint,
    SsipParser,
    build_ssml_with_marks,
    dot_stuff_payload,
    map_pitch,
    map_rate,
    map_volume,
    parse_voice_list,
    parse_word_mark,
    resolve_endpoint,
    sanitize_command_arg,
)
from rune_speech.model import SpeechEvent, SpeechEventKind, SpeechOptions, SpeechState, UtteranceId
from rune_thread.job import ThreadHandle, spawn_job
from rune_thread.key import sleep_ns
from rune_thread.sync import Condvar, Mutex


# ---- codec tests (no sockets) ----------------------------------------------


def test_ssip_parser_handles_multiline_replies_and_async_events() raises:
    var p = SsipParser()
    assert_false(Bool(p.feed_line("249-Alex\ten_US\tnone\r\n")))
    assert_false(Bool(p.feed_line("249-Sora\tja_JP\tnone\r\n")))
    var msg = p.feed_line("249 OK VOICE LIST SENT\r\n")
    assert_true(Bool(msg))
    var m = msg.value().copy()
    assert_true(m.is_reply)
    assert_true(m.reply.is_ok())
    var voices = parse_voice_list(m.reply.lines)
    assert_equal(len(voices), 2)
    assert_equal(voices[0].id, "Alex")
    assert_equal(voices[0].language, "en-US")
    assert_true(voices[0].is_default)
    assert_equal(voices[1].language, "ja-JP")
    assert_false(voices[1].is_default)

    # 701 BEGIN
    assert_false(Bool(p.feed_line("701-42\r\n")))
    assert_false(Bool(p.feed_line("701-1\r\n")))
    var begin = p.feed_line("701 BEGIN\r\n").value().copy()
    assert_false(begin.is_reply)
    assert_equal(begin.event.code, 701)
    assert_equal(begin.event.msg_id, UInt64(42))

    # 700 INDEX MARK
    assert_false(Bool(p.feed_line("700-42\r\n")))
    assert_false(Bool(p.feed_line("700-1\r\n")))
    assert_false(Bool(p.feed_line("700-w6_11\r\n")))
    var mark = p.feed_line("700 INDEX MARK\r\n").value().copy()
    assert_equal(mark.event.code, 700)
    assert_equal(mark.event.msg_id, UInt64(42))
    assert_equal(mark.event.mark, "w6_11")
    var r = parse_word_mark("w6_11")
    assert_true(Bool(r))
    assert_equal(r.value()[0], 6)
    assert_equal(r.value()[1], 11)
    assert_false(Bool(parse_word_mark("bad")))

    # 704 PAUSE, 705 RESUME, 703 CANCEL, 702 END
    var codes: List[Int] = [704, 705, 703, 702]
    for i in range(len(codes)):
        var code = codes[i]
        assert_false(Bool(p.feed_line(String(code) + "-7\r\n")))
        assert_false(Bool(p.feed_line(String(code) + "-1\r\n")))
        var ev = p.feed_line(String(code) + " LABEL\r\n").value().copy()
        assert_equal(ev.event.code, code)
        assert_equal(ev.event.msg_id, UInt64(7))


def test_ssip_parser_ignores_malformed_multibyte_lines_without_panicking() raises:
    var p = SsipParser()
    var bad: List[String] = ["", "2", "200", "200é\r\n", "200😀\r\n", "😀200 OK\r\n", "200\tOK\r\n"]
    for i in range(len(bad)):
        assert_false(Bool(p.feed_line(bad[i])))
    # A valid reply immediately afterwards still parses cleanly.
    var ok = p.feed_line("200 OK\r\n").value().copy()
    assert_true(ok.is_reply)
    assert_equal(ok.reply.code, 200)


def test_dot_stuffing_ssml_marks_and_parameter_mapping() raises:
    var stuffed = dot_stuff_payload(".leading\nnormal\r\n..double")
    assert_equal(stuffed, "..leading\r\nnormal\r\n...double\r\n.\r\n")

    var ssml = build_ssml_with_marks("Hi & <bye>")
    assert_equal(
        ssml,
        '<speak><mark name="w0_2"/>Hi <mark name="w3_4"/>&amp; <mark name="w5_6"/>&lt;<mark name="w6_9"/>bye<mark name="w9_10"/>&gt;</speak>',
    )

    # Mark cap on large inputs: exactly MAX_SSML_MARKS marks.
    var many = String("")
    for _ in range(MAX_SSML_MARKS + 50):
        many += "a "
    var capped = build_ssml_with_marks(many)
    assert_equal(capped.count("<mark name="), MAX_SSML_MARKS)

    assert_equal(map_rate(1.0), 0)
    assert_equal(map_rate(4.0), 100)
    assert_equal(map_pitch(1.0), 0)
    assert_equal(map_pitch(2.0), 100)
    assert_equal(map_pitch(0.5), -100)
    assert_equal(map_volume(1.0), 100)
    assert_equal(map_volume(0.0), -100)
    assert_equal(map_volume(0.5), 0)
    assert_equal(sanitize_command_arg("en-US\r\nQUIT"), "en-USQUIT")


def test_endpoint_resolution_priority() raises:
    var a = resolve_endpoint(
        Optional[String]("unix_socket:/tmp/s.sock"), Optional[String]("/run/user/1"), None
    )
    assert_true(Bool(a))
    assert_true(a.value() == SsipEndpoint.unix("/tmp/s.sock"))

    var b = resolve_endpoint(Optional[String]("inet_socket:127.0.0.1:6561"), None, None)
    assert_true(Bool(b))
    assert_true(b.value() == SsipEndpoint.tcp("127.0.0.1", 6561))

    var c = resolve_endpoint(None, Optional[String]("/run/user/1000"), Optional[String]("/home/u"))
    assert_true(Bool(c))
    assert_true(c.value() == SsipEndpoint.unix("/run/user/1000/speech-dispatcher/speechd.sock"))

    var d = resolve_endpoint(None, None, Optional[String]("/home/u"))
    assert_true(Bool(d))
    assert_true(d.value() == SsipEndpoint.unix("/home/u/.speech-dispatcher/speechd.sock"))


def test_endpoint_resolution_ipv6_and_malformed() raises:
    var raws: List[String] = [
        "inet_socket:[::1]:6561",
        "inet_socket:[::1]",
        "inet_socket:[2001:db8::1]:7000",
        "inet_socket:[fe80::1%eth0]:6562",
        "inet_socket: [::1]:6563 ",
        "inet_socket:::1",
        "inet_socket:fe80::1",
        "inet_socket:fe80::1%eth0",
        "inet_socket:2001:db8::8080",
        "inet_socket:localhost",
    ]
    var hosts: List[String] = ["::1", "::1", "2001:db8::1", "fe80::1%eth0", "::1", "::1", "fe80::1", "fe80::1%eth0", "2001:db8::8080", "localhost"]
    var ports: List[Int] = [6561, 6560, 7000, 6562, 6563, 6560, 6560, 6560, 6560, 6560]
    for i in range(len(raws)):
        var ep = resolve_endpoint(Optional[String](raws[i]), Optional[String]("/run/user/7"), None)
        assert_true(Bool(ep))
        assert_true(ep.value() == SsipEndpoint.tcp(hosts[i], ports[i]))

    var fallback = SsipEndpoint.unix("/run/user/7/speech-dispatcher/speechd.sock")
    var bads: List[String] = [
        "inet_socket:",
        "inet_socket:   ",
        "inet_socket:[]:6560",
        "inet_socket:[::1]:bad",
        "inet_socket:[::1]extra",
        "inet_socket:[::1",
        "inet_socket::6560",
        "inet_socket:127.0.0.1:bad",
        "inet_socket:127.0.0.1:",
        "inet_socket:fe80::1%",
        "inet_socket:fe80::1%eth 0",
        "inet_socket:not:an:ipv6",
        "inet_socket:[fe80::1%]",
        "inet_socket:[fe80::1%]:6560",
        "inet_socket:[fe80::1%eth 0]:6560",
        "inet_socket:[fe80::1%eth\n0]:6560",
        "inet_socket:[not:an:ipv6]",
        "inet_socket:[not:an:ipv6]:6560",
    ]
    for i in range(len(bads)):
        var with_xdg = resolve_endpoint(Optional[String](bads[i]), Optional[String]("/run/user/7"), None)
        assert_true(Bool(with_xdg))
        assert_true(with_xdg.value() == fallback)
        var without = resolve_endpoint(Optional[String](bads[i]), None, None)
        assert_false(Bool(without))


# ---- mock speech-dispatcher -------------------------------------------------
#
# The mock serves `plan.sessions` connections, one after another. Session 0 uses `first_mode`; later
# sessions are normal. Msg ids are `msg_base + session index`. Stalls hold the reply until the test
# calls `release`, or until `stop`. The mock stops when it has served its sessions, or when `stop` is set.

comptime MODE_NORMAL: Int = 0
comptime MODE_STALL_RATE: Int = 1  # no reply to SET SELF RATE until released
comptime MODE_STALL_SPEAK: Int = 2  # no reply to SPEAK until released
comptime MODE_STALL_QUEUE: Int = 3  # no 225 reply after the data terminator until released
comptime MODE_STALL_VOICES: Int = 4  # no reply to LIST SYNTHESIS_VOICES until released
comptime MODE_CLOSE_AFTER_HANDSHAKE: Int = 5  # closes right after the LIST reply

comptime POLL_SLICE_MS: Int = 25
comptime WAIT_LIMIT_MS: Int = 5000


struct Plan(Copyable, ImplicitlyCopyable, Movable):
    var first_mode: Int
    var ssml_ok: Bool
    var msg_base: Int
    var sessions: Int
    var close_after_end: Bool

    def __init__(out self, first_mode: Int, ssml_ok: Bool, msg_base: Int, sessions: Int, close_after_end: Bool):
        self.first_mode = first_mode
        self.ssml_ok = ssml_ok
        self.msg_base = msg_base
        self.sessions = sessions
        self.close_after_end = close_after_end


struct Gate(Movable):
    """State shared between the test thread and the mock thread. Every field is guarded by `m`."""

    var m: Mutex
    var cv: Condvar
    var released: Bool
    var stop: Bool
    var accepted: Int
    var closed: Int
    var quit_seen: Bool
    var commands: List[String]
    var data: List[String]

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.released = False
        self.stop = False
        self.accepted = 0
        self.closed = 0
        self.quit_seen = False
        self.commands = List[String]()
        self.data = List[String]()

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.released = move.released
        self.stop = move.stop
        self.accepted = move.accepted
        self.closed = move.closed
        self.quit_seen = move.quit_seen
        self.commands = move.commands^
        self.data = move.data^


struct Report(Movable):
    """What the mock saw, read after it has stopped."""

    var accepted: Int
    var quit_seen: Bool
    var commands: List[String]
    var data: List[String]

    def __init__(out self, accepted: Int, quit_seen: Bool, var commands: List[String], var data: List[String]):
        self.accepted = accepted
        self.quit_seen = quit_seen
        self.commands = commands^
        self.data = data^

    def __init__(out self, *, deinit move: Self):
        self.accepted = move.accepted
        self.quit_seen = move.quit_seen
        self.commands = move.commands^
        self.data = move.data^


struct Daemon(Movable):
    var handle: Optional[ThreadHandle]
    var gate: Pointer[Gate, MutUntrackedOrigin]
    var endpoint: SsipEndpoint
    var path: String

    def __init__(out self, var handle: ThreadHandle, gate: Pointer[Gate, MutUntrackedOrigin], var endpoint: SsipEndpoint, var path: String):
        self.handle = Optional[ThreadHandle](handle^)
        self.gate = gate
        self.endpoint = endpoint^
        self.path = path^

    def __init__(out self, *, deinit move: Self):
        self.handle = move.handle^
        self.gate = move.gate
        self.endpoint = move.endpoint^
        self.path = move.path^


def _ascii_line(buf: List[UInt8], end: Int) -> String:
    """Bytes [0, end) without the trailing CR, with non-ASCII bytes replaced so the String is valid."""
    var stop = end
    if stop > 0 and buf[stop - 1] == 13:
        stop -= 1
    var out = List[UInt8](capacity=stop)
    for i in range(stop):
        var c = buf[i]
        out.append(c if c < 0x80 else UInt8(63))
    return String(unsafe_from_utf8=Span(out))


def _stop_requested(g: Pointer[Gate, MutUntrackedOrigin]) -> Bool:
    g[].m.lock()
    var s = g[].stop
    g[].m.unlock()
    return s


def _wait_released(g: Pointer[Gate, MutUntrackedOrigin]):
    g[].m.lock()
    var waited = 0
    while not g[].released and not g[].stop and waited < WAIT_LIMIT_MS:
        _ = g[].cv.wait_timeout(g[].m, POLL_SLICE_MS * 1_000_000)
        waited += POLL_SLICE_MS
    g[].m.unlock()


def _accept_or_stop(listen_fd: Int32, g: Pointer[Gate, MutUntrackedOrigin]) -> Int32:
    while True:
        if _stop_requested(g):
            return -1
        var ready = poll_fd(listen_fd, POLLIN, POLL_SLICE_MS)
        if ready < 0:
            return -1
        if ready > 0:
            return accept_conn(listen_fd)


def _read_line(fd: Int32, mut rbuf: List[UInt8], g: Pointer[Gate, MutUntrackedOrigin]) -> Optional[String]:
    while True:
        var n = len(rbuf)
        for i in range(n):
            if rbuf[i] == 10:
                var line = _ascii_line(rbuf, i)
                var rest = List[UInt8](capacity=n - i - 1)
                for j in range(i + 1, n):
                    rest.append(rbuf[j])
                rbuf = rest^
                return line
        if _stop_requested(g):
            return None
        var ready = poll_fd(fd, POLLIN, POLL_SLICE_MS)
        if ready < 0:
            return None
        if ready == 0:
            continue
        var chunk = List[UInt8](length=4096, fill=0)
        var got = recv_into(fd, chunk)
        if got <= 0:
            return None
        for i in range(got):
            rbuf.append(chunk[i])


def _queued_block(msg: Int) -> String:
    var m = String(msg)
    return (
        "225-" + m + "\r\n225 OK MESSAGE QUEUED\r\n"
        + "701-" + m + "\r\n701-1\r\n701 BEGIN\r\n"
        + "700-" + m + "\r\n700-1\r\n700-w0_5\r\n700 INDEX MARK\r\n"
        + "700-" + m + "\r\n700-1\r\n700-w6_11\r\n700 INDEX MARK\r\n"
        + "702-" + m + "\r\n702-1\r\n702 END\r\n"
    )


def _serve(fd: Int32, g: Pointer[Gate, MutUntrackedOrigin], plan: Plan, mode: Int, msg: Int):
    var rbuf = List[UInt8]()
    var in_data = False
    while True:
        var got = _read_line(fd, rbuf, g)
        if not got:
            return
        var line = got.value()
        if in_data:
            if line == ".":
                in_data = False
                if mode == MODE_STALL_QUEUE:
                    _wait_released(g)
                    _ = send_text(fd, "225-55\r\n225 OK LATE\r\n701-55\r\n701-1\r\n701 BEGIN\r\n702-55\r\n702-1\r\n702 END\r\n")
                    return
                _ = send_text(fd, _queued_block(msg))
                if plan.close_after_end:
                    return
            else:
                g[].m.lock()
                g[].data.append(line)
                g[].m.unlock()
            continue
        g[].m.lock()
        g[].commands.append(line)
        g[].m.unlock()
        if line == "QUIT":
            g[].m.lock()
            g[].quit_seen = True
            g[].m.unlock()
            _ = send_text(fd, "231 HAPPY HACKING\r\n")
            return
        if line.startswith("SET SELF CLIENT_NAME"):
            _ = send_text(fd, "208 OK CLIENT NAME SET\r\n")
        elif line == "SET SELF SSML_MODE ON":
            if plan.ssml_ok:
                _ = send_text(fd, "200 OK SSML MODE SET\r\n")
            else:
                _ = send_text(fd, "500 ERR SSML NOT SUPPORTED\r\n")
        elif line == "LIST SYNTHESIS_VOICES":
            if mode == MODE_STALL_VOICES:
                _wait_released(g)
                return
            _ = send_text(fd, "249-MockVoice\ten_US\tnone\r\n249 OK VOICE LIST SENT\r\n")
            if mode == MODE_CLOSE_AFTER_HANDSHAKE:
                return
        elif line.startswith("SET SELF RATE") and mode == MODE_STALL_RATE:
            _wait_released(g)
            _ = send_text(fd, "200 OK LATE\r\n")
            return
        elif line == "SPEAK":
            if mode == MODE_STALL_SPEAK:
                _wait_released(g)
                _ = send_text(fd, "230 OK LATE\r\n")
                return
            _ = send_text(fd, "230 OK RECEIVING DATA\r\n")
            in_data = True
        else:
            _ = send_text(fd, "200 OK\r\n")


def run_daemon(gate_addr: Int, listen_fd: Int32, plan: Plan) -> Int:
    var g = Pointer[Gate, MutUntrackedOrigin](unsafe_from_address=gate_addr)
    for s in range(plan.sessions):
        var fd = _accept_or_stop(listen_fd, g)
        if fd < 0:
            break
        g[].m.lock()
        g[].accepted += 1
        g[].m.unlock()
        var mode = plan.first_mode if s == 0 else MODE_NORMAL
        _serve(fd, g, plan, mode, plan.msg_base + s)
        close_fd(fd)
        g[].m.lock()
        g[].closed += 1
        g[].cv.notify_all()
        g[].m.unlock()
    close_fd(listen_fd)
    return 0


def _unix_path() -> String:
    var pid = Int(external_call["getpid", Int32]())
    return "/tmp/rune-ssip-" + String(pid) + "-" + String(perf_counter_ns() % 1_000_000_000) + ".sock"


def start_daemon(plan: Plan, tcp: Bool) raises -> Daemon:
    var gate = unsafe_alloc[Gate](1)
    gate.unsafe_write(Gate())
    var listen_fd: Int32
    var endpoint: SsipEndpoint
    var path = String()
    if tcp:
        var bound = listen_tcp("127.0.0.1", 0)
        listen_fd = bound[0]
        endpoint = SsipEndpoint.tcp("127.0.0.1", bound[1])
    else:
        path = _unix_path()
        listen_fd = listen_unix(path)
        endpoint = SsipEndpoint.unix(path)
    if listen_fd < 0:
        raise Error("mock daemon could not listen")
    var gate_addr = Int(gate)
    var fd = listen_fd
    var p = plan.copy()

    def job() raises {var gate_addr, var fd, var p} -> Int:
        return run_daemon(gate_addr, fd, p)

    var handle = spawn_job(job)
    return Daemon(handle^, gate, endpoint^, path^)


def release(d: Daemon):
    d.gate[].m.lock()
    d.gate[].released = True
    d.gate[].cv.notify_all()
    d.gate[].m.unlock()


def wait_closed(d: Daemon, count: Int):
    """Blocks until the mock has finished `count` sessions (bounded)."""
    d.gate[].m.lock()
    var waited = 0
    while d.gate[].closed < count and waited < WAIT_LIMIT_MS:
        _ = d.gate[].cv.wait_timeout(d.gate[].m, POLL_SLICE_MS * 1_000_000)
        waited += POLL_SLICE_MS
    d.gate[].m.unlock()


def finish_daemon(var d: Daemon) raises -> Report:
    """Stops the mock, joins its thread, and returns what it saw. Frees the shared state."""
    var gate = d.gate
    var path = d.path.copy()
    gate[].m.lock()
    gate[].stop = True
    gate[].cv.notify_all()
    gate[].m.unlock()
    var handle = d.handle.take()
    var joined = handle^.join()
    var report = Report(gate[].accepted, gate[].quit_seen, gate[].commands.copy(), gate[].data.copy())
    gate.unsafe_deinit_pointee()
    gate.unsafe_free()
    if path.byte_length() > 0:
        unlink_path(path)
    if not joined.ok:
        raise Error("mock daemon failed: " + joined.error)
    return report^


# ---- driving Speech over the mock -------------------------------------------


def _pump(mut speech: Speech[LinuxBackend]):
    var ob = List[SpeechEvent]()
    speech.engine.backend.pump(ob)
    for e in ob:
        speech.deliver(e)


def _count(seen: List[SpeechEvent], id: UtteranceId, kind: SpeechEventKind) -> Int:
    var n = 0
    for e in seen:
        if e.kind == kind and e.id == id:
            n += 1
    return n


def _extend(mut dst: List[SpeechEvent], src: List[SpeechEvent]):
    for e in src:
        dst.append(e)


def _run_until(
    mut speech: Speech[LinuxBackend], id: UtteranceId, kind: SpeechEventKind, budget_ms: Int
) -> List[SpeechEvent]:
    """Pumps and collects events until `kind` for `id` arrives, or the budget runs out."""
    var seen = List[SpeechEvent]()
    var waited = 0
    while True:
        _pump(speech)
        _extend(seen, speech.take_events())
        if _count(seen, id, kind) > 0 or waited >= budget_ms:
            return seen^
        sleep_ns(5_000_000)
        waited += 5


def _speech(ep: SsipEndpoint, timeout_ms: Int) -> Speech[LinuxBackend]:
    return Speech[LinuxBackend](LinuxBackend.with_endpoint(ep.copy(), timeout_ms))


# ---- black-box LinuxBackend tests -------------------------------------------


def test_mock_daemon_round_trip_over_unix_and_tcp() raises:
    for tcp in [False, True]:
        var d = start_daemon(Plan(MODE_NORMAL, True, 99, 1, False), tcp)
        var speech = _speech(d.endpoint, 2000)
        assert_true(speech.is_available())
        var voices = speech.voices()
        assert_equal(len(voices), 1)
        assert_equal(voices[0].id, "MockVoice")
        assert_equal(voices[0].language, "en-US")

        var id = speech.speak("Hello world", SpeechOptions().with_voice("MockVoice"))
        var seen = _run_until(speech, id, SpeechEventKind.Finished, 3000)
        assert_equal(len(seen), 4)
        assert_true(seen[0].kind == SpeechEventKind.Started and seen[0].id == id)
        assert_true(seen[1].kind == SpeechEventKind.Word and seen[1].start == 0 and seen[1].end == 5)
        assert_true(seen[2].kind == SpeechEventKind.Word and seen[2].start == 6 and seen[2].end == 11)
        assert_true(seen[3].kind == SpeechEventKind.Finished and seen[3].id == id)
        assert_true(speech.state() == SpeechState.Idle)

        speech.shutdown()
        var report = finish_daemon(d^)
        assert_true(report.quit_seen)


def test_ssml_rejection_falls_back_to_plain_text() raises:
    var d = start_daemon(Plan(MODE_NORMAL, False, 11, 1, False), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    var id = speech.speak(".leading & <tag>", SpeechOptions())
    var seen = _run_until(speech, id, SpeechEventKind.Finished, 3000)
    assert_equal(_count(seen, id, SpeechEventKind.Finished), 1)
    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(len(report.data), 1)
    assert_equal(report.data[0], "..leading & <tag>")


def test_set_rate_timeout_disconnects_and_reconnects_cleanly() raises:
    var d = start_daemon(Plan(MODE_STALL_RATE, True, 77, 2, False), False)
    var speech = _speech(d.endpoint, 300)
    assert_true(speech.is_available())

    var id1 = speech.speak("first", SpeechOptions().with_rate(1.25))
    var seen1 = _run_until(speech, id1, SpeechEventKind.Failed, 3000)
    assert_equal(_count(seen1, id1, SpeechEventKind.Failed), 1)

    release(d)
    wait_closed(d, 1)
    var id2 = speech.speak("second", SpeechOptions())
    var seen2 = _run_until(speech, id2, SpeechEventKind.Finished, 3000)
    assert_equal(_count(seen2, id2, SpeechEventKind.Started), 1)
    assert_equal(_count(seen2, id2, SpeechEventKind.Finished), 1)
    assert_true(speech.state() == SpeechState.Idle)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 2)


def test_speak_queue_reply_timeout_does_not_bind_late_msg_id() raises:
    var d = start_daemon(Plan(MODE_STALL_QUEUE, True, 55, 2, False), False)
    var speech = _speech(d.endpoint, 300)
    assert_true(speech.is_available())
    var all = List[SpeechEvent]()

    var id1 = speech.speak("first", SpeechOptions())
    var seen1 = _run_until(speech, id1, SpeechEventKind.Failed, 3000)
    _extend(all, seen1)
    assert_equal(_count(all, id1, SpeechEventKind.Failed), 1)

    release(d)
    wait_closed(d, 1)
    var id2 = speech.speak("second", SpeechOptions())
    var seen2 = _run_until(speech, id2, SpeechEventKind.Finished, 3000)
    _extend(all, seen2)
    assert_equal(_count(all, id2, SpeechEventKind.Started), 1)
    assert_equal(_count(all, id2, SpeechEventKind.Finished), 1)
    # The late 225-55 / 701 / 702 block arrived after the timeout: it must not reach `first`.
    assert_equal(_count(all, id1, SpeechEventKind.Started), 0)
    assert_equal(_count(all, id1, SpeechEventKind.Finished), 0)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 2)


def test_list_voices_timeout_fails_handshake() raises:
    var d = start_daemon(Plan(MODE_STALL_VOICES, True, 1, 1, False), False)
    var speech = _speech(d.endpoint, 300)
    assert_false(speech.is_available())
    release(d)
    wait_closed(d, 1)
    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 1)


def test_dropped_connection_between_utterances_is_redialed() raises:
    var d = start_daemon(Plan(MODE_NORMAL, True, 5, 2, True), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    var all = List[SpeechEvent]()

    var id1 = speech.speak("first", SpeechOptions())
    var seen1 = _run_until(speech, id1, SpeechEventKind.Finished, 3000)
    _extend(all, seen1)
    wait_closed(d, 1)

    var id2 = speech.speak("second", SpeechOptions())
    var seen2 = _run_until(speech, id2, SpeechEventKind.Finished, 3000)
    _extend(all, seen2)
    assert_equal(_count(all, id1, SpeechEventKind.Finished), 1)
    assert_equal(_count(all, id2, SpeechEventKind.Started), 1)
    assert_equal(_count(all, id2, SpeechEventKind.Finished), 1)
    assert_equal(_count(all, id2, SpeechEventKind.Failed), 0)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 2)


def test_speak_reply_timeout_fails_once_then_reconnects() raises:
    var d = start_daemon(Plan(MODE_STALL_SPEAK, True, 91, 2, False), False)
    var speech = _speech(d.endpoint, 300)
    assert_true(speech.is_available())

    var id1 = speech.speak("stall", SpeechOptions())
    var seen1 = _run_until(speech, id1, SpeechEventKind.Failed, 3000)
    assert_equal(_count(seen1, id1, SpeechEventKind.Failed), 1)

    release(d)
    wait_closed(d, 1)
    var id2 = speech.speak("after", SpeechOptions())
    var seen2 = _run_until(speech, id2, SpeechEventKind.Finished, 3000)
    assert_equal(_count(seen2, id2, SpeechEventKind.Finished), 1)
    assert_equal(_count(seen2, id1, SpeechEventKind.Failed), 0)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 2)


def test_shutdown_sends_cancel_then_quit() raises:
    var d = start_daemon(Plan(MODE_NORMAL, True, 1, 1, False), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    speech.shutdown()
    var report = finish_daemon(d^)
    assert_true(report.quit_seen)
    var n = len(report.commands)
    assert_true(n >= 2)
    assert_equal(report.commands[n - 2], "CANCEL SELF")
    assert_equal(report.commands[n - 1], "QUIT")


def test_is_available_reuses_live_connection() raises:
    var d = start_daemon(Plan(MODE_NORMAL, True, 1, 1, False), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    assert_true(speech.is_available())
    assert_true(speech.is_available())
    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 1)


def test_shutdown_after_daemon_closed_returns() raises:
    var d = start_daemon(Plan(MODE_CLOSE_AFTER_HANDSHAKE, True, 1, 1, False), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    wait_closed(d, 1)
    # CANCEL goes to a peer that has closed: shutdown must neither block nor send QUIT.
    speech.shutdown()
    assert_true(speech.state() == SpeechState.Idle)
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 1)
    assert_false(report.quit_seen)


def test_repeated_reconnects_each_complete_an_utterance() raises:
    var d = start_daemon(Plan(MODE_NORMAL, True, 40, 3, True), False)
    var speech = _speech(d.endpoint, 2000)
    assert_true(speech.is_available())
    var all = List[SpeechEvent]()
    for i in range(3):
        var id = speech.speak("utterance " + String(i), SpeechOptions())
        var seen = _run_until(speech, id, SpeechEventKind.Finished, 3000)
        _extend(all, seen)
        assert_equal(_count(all, id, SpeechEventKind.Finished), 1)
        wait_closed(d, i + 1)
    for e in all:
        assert_false(e.kind == SpeechEventKind.Failed)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 3)


# ---- threaded slot, retirement and reentrant workers ------------------------


struct _Latch(Movable):
    """A one-shot flag with a wait. Guarded by its own mutex."""

    var m: Mutex
    var cv: Condvar
    var is_set: Bool

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.is_set = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.is_set = move.is_set


def _latch_new() -> Int:
    var p = unsafe_alloc[_Latch](1)
    p.unsafe_write(_Latch())
    return Int(p)


def _latch_free(addr: Int):
    var p = Pointer[_Latch, MutUntrackedOrigin](unsafe_from_address=addr)
    p.unsafe_deinit_pointee()
    p.unsafe_free()


def _latch_set(addr: Int):
    var l = Pointer[_Latch, MutUntrackedOrigin](unsafe_from_address=addr)
    l[].m.lock()
    l[].is_set = True
    l[].cv.notify_all()
    l[].m.unlock()


def _latch_is_set(addr: Int) -> Bool:
    var l = Pointer[_Latch, MutUntrackedOrigin](unsafe_from_address=addr)
    l[].m.lock()
    var out = l[].is_set
    l[].m.unlock()
    return out


def _latch_wait(addr: Int, budget_ms: Int) -> Bool:
    var l = Pointer[_Latch, MutUntrackedOrigin](unsafe_from_address=addr)
    l[].m.lock()
    var waited = 0
    while not l[].is_set and waited < budget_ms:
        _ = l[].cv.wait_timeout(l[].m, POLL_SLICE_MS * 1_000_000)
        waited += POLL_SLICE_MS
    var out = l[].is_set
    l[].m.unlock()
    return out


def _await_done(hub: Int, cell: Int, budget_ms: Int) -> Bool:
    var waited = 0
    while not done_is_set(hub, cell) and waited < budget_ms:
        sleep_ns(5_000_000)
        waited += 5
    return done_is_set(hub, cell)


def _is_avail(hub: Int) -> Bool:
    var err = ensure_connected(hub)
    return not err


def test_detach_conn_and_try_send_slot_prevent_post_drain_drops() raises:
    # A send before detach is visible to the drain. A send after detach fails and leaves the receiver alone.
    var hub = new_hub(SsipEndpoint.unix("/nonexistent/rune-unused-1.sock"), False, 100, False)
    var conn1 = new_test_connection(hub)
    var io1 = conn1.io
    var rx1 = io_retain(hub, io1)
    var disc1 = io_retain(hub, io1)
    install_active(hub, conn1^)
    assert_equal(try_send_on_slot(hub, Cmd(CMD_SPEAK, 1, "first", SpeechOptions())), "")
    var removed = take_detached(detach_conn(hub, disc1))
    assert_true(removed.io != 0)
    assert_true(io_is_disconnected(hub, disc1))
    assert_equal(active_io(hub), 0)
    assert_true(try_send_on_slot(hub, Cmd(CMD_SPEAK, 2, "late", SpeechOptions())) != "")
    assert_true(try_send_on_slot(hub, Cmd(CMD_SHUTDOWN, 0, String(), SpeechOptions())) != "")
    var first = cmd_rx_try_recv(hub, rx1)
    assert_equal(first[0], RX_OK)
    assert_true(first[1].value().kind == CMD_SPEAK and first[1].value().id == 1)
    assert_equal(cmd_rx_try_recv(hub, rx1)[0], RX_EMPTY)
    conn_release(hub, removed^)
    assert_equal(cmd_rx_try_recv(hub, rx1)[0], RX_DISCONNECTED)

    # A disconnected flag set under a live receiver (a reader EOF) rejects the send and leaves the receiver empty.
    var conn_eof = new_test_connection(hub)
    var eof_io = conn_eof.io
    var rx_eof = io_retain(hub, eof_io)
    set_disconnected(hub, eof_io)
    install_active(hub, conn_eof^)
    assert_true(try_send_on_slot(hub, Cmd(CMD_PAUSE, 0, String(), SpeechOptions())) != "")
    assert_equal(cmd_rx_try_recv(hub, rx_eof)[0], RX_EMPTY)

    # A dropped receiver (disconnected still false) rejects the send and sets disconnected.
    var conn_dead = new_test_connection(hub)
    var dead_io = conn_dead.io
    var rx_dead = io_retain(hub, dead_io)
    cmd_rx_drop(hub, rx_dead)
    install_active(hub, conn_dead^)
    assert_true(try_send_on_slot(hub, Cmd(CMD_PAUSE, 0, String(), SpeechOptions())) != "")
    assert_true(io_is_disconnected(hub, dead_io))

    # Identity is the connection: a stale disconnect must not clear a replacement connection.
    var conn_a = new_test_connection(hub)
    var a_io = conn_a.io
    var disc_a = io_retain(hub, a_io)
    conn_release(hub, conn_a^)
    var conn_b = new_test_connection(hub)
    var b_io = conn_b.io
    var rx_b = io_retain(hub, b_io)
    var disc_b = io_retain(hub, b_io)
    install_active(hub, conn_b^)
    var none_a = take_detached(detach_conn(hub, disc_a))
    assert_equal(none_a.io, 0)
    assert_true(io_is_disconnected(hub, disc_a))
    assert_false(io_is_disconnected(hub, b_io))
    assert_equal(active_io(hub), b_io)
    assert_equal(try_send_on_slot(hub, Cmd(CMD_RESUME, 0, String(), SpeechOptions())), "")
    assert_equal(cmd_rx_try_recv(hub, rx_b)[0], RX_OK)
    var detached_b = take_detached(detach_conn(hub, disc_b))
    assert_equal(detached_b.io, b_io)
    assert_equal(take_detached(detach_conn(hub, disc_b)).io, 0)
    conn_release(hub, detached_b^)

    # Concurrent send against detach and drain: each send that succeeded is drained, each failed one never lands.
    for _ in range(64):
        var rh = new_hub(SsipEndpoint.unix("/nonexistent/rune-unused-1.sock"), False, 100, False)
        var conn = new_test_connection(rh)
        var cio = conn.io
        var rx = io_retain(rh, cio)
        install_active(rh, conn^)

        def send_once() raises {var rh} -> Int:
            if try_send_on_slot(rh, Cmd(CMD_PAUSE, 0, String(), SpeechOptions())) == "":
                return 1
            return 0

        var sender = worker_from(spawn_job(send_once), new_done_cell())
        var detached = take_detached(detach_conn(rh, cio))
        var drained = 0
        while cmd_rx_try_recv(rh, rx)[0] == RX_OK:
            drained += 1
        var sent = sender^.join()
        assert_equal(drained, sent)
        assert_equal(cmd_rx_try_recv(rh, rx)[0], RX_EMPTY)
        conn_release(rh, detached^)
        cmd_rx_drop(rh, rx)
        destroy_hub(rh)

    io_release(hub, rx1)
    io_release(hub, disc1)
    io_release(hub, rx_eof)
    io_release(hub, disc_a)
    io_release(hub, rx_b)
    io_release(hub, disc_b)
    destroy_hub(hub)


def test_writer_timeout_clears_conn_slot_before_reporting_failure() raises:
    # The stalled SPEAK queue reply times out. The slot must be cleared before the Failed event is seen.
    var d = start_daemon(Plan(MODE_STALL_QUEUE, True, 77, 2, False), False)
    var speech = _speech(d.endpoint, 100)
    assert_true(speech.is_available())
    assert_true(speech.engine.backend.has_conn())

    var id1 = speech.speak("stall", SpeechOptions())
    var seen1 = _run_until(speech, id1, SpeechEventKind.Failed, 3000)
    assert_equal(_count(seen1, id1, SpeechEventKind.Failed), 1)
    assert_false(speech.engine.backend.has_conn())

    release(d)
    wait_closed(d, 1)
    var id2 = speech.speak("after", SpeechOptions())
    var seen2 = _run_until(speech, id2, SpeechEventKind.Finished, 3000)
    assert_equal(_count(seen2, id2, SpeechEventKind.Finished), 1)
    assert_true(speech.state() == SpeechState.Idle)

    speech.shutdown()
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 2)


def test_detach_conn_retires_handles_and_shutdown_joins_them() raises:
    # Detach moves the writer and reader into the retired list. Shutdown joins both, in order.
    # Observations go through test-owned latches: a join frees the worker's done cell.
    var backend = LinuxBackend.with_endpoint(SsipEndpoint.unix("/nonexistent/rune-unused-3.sock"), 100)
    var hub = backend.hub
    var w_latch = _latch_new()
    var r_latch = _latch_new()
    var w_fin = _latch_new()
    var r_fin = _latch_new()
    var shut_fin = _latch_new()
    var w_done = new_done_cell()
    var r_done = new_done_cell()

    def w_job() raises {var hub, var w_latch, var w_fin, var w_done} -> Int:
        assert_true(_latch_wait(w_latch, 3000))
        mark_done(hub, w_done)
        _latch_set(w_fin)
        return 0

    def r_job() raises {var hub, var r_latch, var r_fin, var r_done} -> Int:
        assert_true(_latch_wait(r_latch, 3000))
        mark_done(hub, r_done)
        _latch_set(r_fin)
        return 0

    var w = worker_from(spawn_job(w_job), w_done)
    var r = worker_from(spawn_job(r_job), r_done)
    var w_id = w.id()
    var r_id = r.id()

    var conn = new_test_connection(hub)
    var disc = io_retain(hub, conn.io)
    set_conn_writer_reader(conn, w^, r^)
    install_active(hub, conn^)
    var detached = take_detached(detach_conn(hub, disc))
    assert_true(detached.io != 0)
    assert_true(not detached.writer)
    assert_true(not detached.reader)
    conn_release(hub, detached^)
    var ids = retired_ids(hub)
    assert_equal(len(ids), 2)
    assert_equal(ids[0], w_id)
    assert_equal(ids[1], r_id)

    def shut_job() raises {var hub, var shut_fin} -> Int:
        shutdown_hub(hub)
        _latch_set(shut_fin)
        return 0

    var shut = worker_from(spawn_job(shut_job), new_done_cell())
    sleep_ns(20_000_000)
    assert_false(_latch_is_set(shut_fin))  # shutdown waits for the retired writer

    _latch_set(w_latch)
    assert_true(_latch_wait(w_fin, 3000))
    sleep_ns(20_000_000)
    assert_false(_latch_is_set(shut_fin))  # ...and then for the retired reader

    _latch_set(r_latch)
    _ = shut^.join()
    assert_true(_latch_is_set(r_fin))
    assert_true(_latch_is_set(shut_fin))
    assert_equal(len(retired_ids(hub)), 0)
    _latch_free(w_latch)
    _latch_free(r_latch)
    _latch_free(w_fin)
    _latch_free(r_fin)
    _latch_free(shut_fin)


def test_ensure_connected_drains_and_joins_retired_handles() raises:
    # `is_available` joins a retired handle before it dials, and also on the fast path.
    var d = start_daemon(Plan(MODE_NORMAL, True, 77, 1, False), False)
    var backend = LinuxBackend.with_endpoint(d.endpoint.copy(), 200)
    var hub = backend.hub

    var rel = _latch_new()
    var h1_fin = _latch_new()
    var h1_done = new_done_cell()

    def h1_job() raises {var rel, var h1_fin, var h1_done, var hub} -> Int:
        assert_true(_latch_wait(rel, 3000))
        mark_done(hub, h1_done)
        _latch_set(h1_fin)
        return 0

    push_retired(hub, worker_from(spawn_job(h1_job), h1_done))

    var avail_fin = _latch_new()
    var avail_done = new_done_cell()

    def avail_job() raises {var hub, var avail_fin, var avail_done} -> Int:
        assert_true(_is_avail(hub))
        mark_done(hub, avail_done)
        _latch_set(avail_fin)
        return 0

    var avail = worker_from(spawn_job(avail_job), avail_done)
    sleep_ns(20_000_000)
    assert_false(_latch_is_set(avail_fin))  # is_available must join the retired handle first
    _latch_set(rel)
    assert_true(_latch_wait(h1_fin, 3000))
    assert_true(_latch_wait(avail_fin, 3000))
    _ = avail^.join()
    assert_equal(len(retired_ids(hub)), 0)

    # Fast path: a live connection still drains newly retired handles.
    var h2_fin = _latch_new()
    var h2_done = new_done_cell()

    def h2_job() raises {var hub, var h2_fin, var h2_done} -> Int:
        mark_done(hub, h2_done)
        _latch_set(h2_fin)
        return 0

    push_retired(hub, worker_from(spawn_job(h2_job), h2_done))
    assert_true(_is_avail(hub))
    assert_true(_latch_is_set(h2_fin))
    assert_equal(len(retired_ids(hub)), 0)

    shutdown_hub(hub)
    _latch_free(rel)
    _latch_free(h1_fin)
    _latch_free(avail_fin)
    _latch_free(h2_fin)
    var report = finish_daemon(d^)
    assert_equal(report.accepted, 1)


def test_reentrant_workers_defer_all_retired_joins_for_external_shutdown() raises:
    # Two workers that are the connection's writer and reader call back into the backend. Each one defers
    # its own handle and the other's, and only an outside shutdown joins them.
    var backend = LinuxBackend.with_endpoint(SsipEndpoint.unix("/nonexistent/rune-unused-5.sock"), 100)
    var hub = backend.hub
    var arm_w = _latch_new()
    var arm_r = _latch_new()
    var rel_w = _latch_new()
    var rel_r = _latch_new()
    var done_w = _latch_new()
    var done_r = _latch_new()
    var w_fin = _latch_new()
    var r_fin = _latch_new()
    var shut_fin = _latch_new()
    var w_done = new_done_cell()
    var r_done = new_done_cell()

    def writer_job() raises {var hub, var arm_w, var arm_r, var rel_w, var done_w, var w_fin, var w_done} -> Int:
        assert_true(_latch_wait(arm_w, 3000))
        assert_false(_is_avail(hub))  # retires writer and reader from the disconnected connection
        _latch_set(arm_r)
        assert_equal(len(take_joinable_hub(hub)), 0)
        assert_false(_is_avail(hub))
        _latch_set(done_w)
        assert_true(_latch_wait(rel_w, 3000))
        mark_done(hub, w_done)
        _latch_set(w_fin)
        return 0

    def reader_job() raises {var hub, var arm_r, var done_r, var rel_r, var r_fin, var r_done} -> Int:
        assert_true(_latch_wait(arm_r, 3000))
        assert_equal(len(take_joinable_hub(hub)), 0)
        assert_false(_is_avail(hub))
        _latch_set(done_r)
        assert_true(_latch_wait(rel_r, 3000))
        mark_done(hub, r_done)
        _latch_set(r_fin)
        return 0

    var wk = worker_from(spawn_job(writer_job), w_done)
    var rk = worker_from(spawn_job(reader_job), r_done)
    var w_id = wk.id()
    var r_id = rk.id()

    var conn = new_test_connection(hub)
    set_conn_writer_reader(conn, wk^, rk^)
    set_disconnected(hub, conn.io)
    install_active(hub, conn^)
    _latch_set(arm_w)
    assert_true(_latch_wait(done_w, 3000))
    assert_true(_latch_wait(done_r, 3000))
    assert_equal(active_io(hub), 0)
    var ids = retired_ids(hub)
    assert_equal(len(ids), 2)
    assert_equal(ids[0], w_id)
    assert_equal(ids[1], r_id)

    def shut_job() raises {var hub, var shut_fin} -> Int:
        shutdown_hub(hub)
        _latch_set(shut_fin)
        return 0

    var shut = worker_from(spawn_job(shut_job), new_done_cell())
    sleep_ns(20_000_000)
    assert_false(_latch_is_set(shut_fin))
    _latch_set(rel_w)
    assert_true(_latch_wait(w_fin, 3000))
    sleep_ns(20_000_000)
    assert_false(_latch_is_set(shut_fin))  # external shutdown still waits for the reader
    _latch_set(rel_r)
    _ = shut^.join()
    assert_true(_latch_is_set(r_fin))
    assert_true(_latch_is_set(shut_fin))
    assert_equal(len(retired_ids(hub)), 0)
    _latch_free(arm_w)
    _latch_free(arm_r)
    _latch_free(rel_w)
    _latch_free(rel_r)
    _latch_free(done_w)
    _latch_free(done_r)
    _latch_free(w_fin)
    _latch_free(r_fin)
    _latch_free(shut_fin)


def test_worker_reaps_finished_retired_peer_only() raises:
    # On a worker, take_joinable reaps only finished peers. It never reaps itself or a live handle.
    var backend = LinuxBackend.with_endpoint(SsipEndpoint.unix("/nonexistent/rune-unused-6.sock"), 100)
    var hub = backend.hub

    var fin_done = new_done_cell()

    def fin_job() raises {var hub, var fin_done} -> Int:
        mark_done(hub, fin_done)
        return 0

    var fin = worker_from(spawn_job(fin_job), fin_done)
    var fin_id = fin.id()
    assert_true(_await_done(hub, fin_done, 3000))

    var rel = _latch_new()
    var live_done = new_done_cell()

    def live_job() raises {var hub, var rel, var live_done} -> Int:
        assert_true(_latch_wait(rel, 3000))
        mark_done(hub, live_done)
        return 0

    var live = worker_from(spawn_job(live_job), live_done)
    var live_id = live.id()
    push_retired(hub, fin^)
    push_retired(hub, live^)

    var arm = _latch_new()
    var w_done = new_done_cell()

    def worker_job() raises {var hub, var arm, var w_done, var fin_id} -> Int:
        assert_true(_latch_wait(arm, 3000))
        var ready = take_joinable_hub(hub)
        assert_equal(len(ready), 1)
        assert_equal(ready[0], fin_id)
        assert_equal(len(take_joinable_hub(hub)), 0)
        mark_done(hub, w_done)
        return 0

    var worker = worker_from(spawn_job(worker_job), w_done)
    var w_id = worker.id()
    push_retired(hub, worker^)
    _latch_set(arm)
    assert_true(_await_done(hub, w_done, 3000))

    var ids = retired_ids(hub)
    assert_equal(len(ids), 2)
    assert_equal(ids[0], live_id)
    assert_equal(ids[1], w_id)
    _latch_set(rel)
    var rest = take_joinable_hub(hub)
    assert_equal(len(rest), 2)
    _latch_free(rel)
    _latch_free(arm)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
