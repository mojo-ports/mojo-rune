# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the golden diff for linux/mod.mojo (LinuxBackend over SSIP).

Drives `Speech[LinuxBackend]` against an in-process mock speech-dispatcher with the same two scenarios
as `rust/src/main.rs`, which drives the upstream Linux client through `Speech::new()` with
SPEECHD_ADDRESS pointing at its own mock. Both sides print the same lines: the scenario name, the
availability, the voice list, the event stream and the commands and data the daemon received.
The mock runs on a `rune_thread` job; every wait is bounded.
Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_speech/golden/linux/golden.mojo
Compare with the Rust printer run in a Linux container (the upstream client is Linux only).
"""

from std.ffi import external_call
from std.memory.alloc import unsafe_alloc
from rune_speech.lib import Speech
from rune_speech.linux.mod import LinuxBackend
from rune_speech.linux.sock import (
    POLLIN,
    accept_conn,
    close_fd,
    listen_unix,
    poll_fd,
    recv_into,
    send_text,
    unlink_path,
)
from rune_speech.linux.ssip import SsipEndpoint
from rune_speech.model import SpeechEvent, SpeechEventKind, SpeechOptions
from rune_thread.job import ThreadHandle, spawn_job
from rune_thread.key import sleep_ns
from rune_thread.sync import Mutex


comptime POLL_SLICE_MS: Int = 25
comptime WAIT_BUDGET_MS: Int = 5000


struct Gate(Movable):
    """Shared between the test thread and the mock thread. `log` and `stop` are guarded by `m`."""

    var m: Mutex
    var stop: Bool
    var log: List[String]

    def __init__(out self):
        self.m = Mutex()
        self.stop = False
        self.log = List[String]()

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.stop = move.stop
        self.log = move.log^



def _stop_requested(g: Pointer[Gate, MutUntrackedOrigin]) -> Bool:
    g[].m.lock()
    var s = g[].stop
    g[].m.unlock()
    return s


def _log(g: Pointer[Gate, MutUntrackedOrigin], line: String):
    g[].m.lock()
    g[].log.append(line)
    g[].m.unlock()


def _ascii_line(buf: List[UInt8], end: Int) -> String:
    var stop = end
    if stop > 0 and buf[stop - 1] == 13:
        stop -= 1
    var out = List[UInt8](capacity=stop)
    for i in range(stop):
        var c = buf[i]
        out.append(c if c < 0x80 else UInt8(63))
    return String(unsafe_from_utf8=Span(out))


def _accept_or_stop(listen_fd: Int32, g: Pointer[Gate, MutUntrackedOrigin]) -> Int32:
    var waited = 0
    while waited < WAIT_BUDGET_MS:
        if _stop_requested(g):
            return -1
        var ready = poll_fd(listen_fd, POLLIN, POLL_SLICE_MS)
        if ready < 0:
            return -1
        if ready > 0:
            return accept_conn(listen_fd)
        waited += POLL_SLICE_MS
    return -1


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


def _serve(fd: Int32, g: Pointer[Gate, MutUntrackedOrigin], ssml_ok: Bool, msg: Int):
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
                _ = send_text(fd, _queued_block(msg))
            else:
                _log(g, "data " + line)
            continue
        _log(g, "cmd " + line)
        if line == "QUIT":
            _ = send_text(fd, "231 HAPPY HACKING\r\n")
            return
        if line.startswith("SET SELF CLIENT_NAME"):
            _ = send_text(fd, "208 OK CLIENT NAME SET\r\n")
        elif line == "SET SELF SSML_MODE ON":
            if ssml_ok:
                _ = send_text(fd, "200 OK SSML MODE SET\r\n")
            else:
                _ = send_text(fd, "500 ERR SSML NOT SUPPORTED\r\n")
        elif line == "LIST SYNTHESIS_VOICES":
            _ = send_text(fd, "249-MockVoice\ten_US\tnone\r\n249 OK VOICE LIST SENT\r\n")
        elif line == "SPEAK":
            _ = send_text(fd, "230 OK RECEIVING DATA\r\n")
            in_data = True
        else:
            _ = send_text(fd, "200 OK\r\n")


def _session(gate_addr: Int, listen_fd: Int32, ssml_ok: Bool, msg: Int) -> Int:
    var g = Pointer[Gate, MutUntrackedOrigin](unsafe_from_address=gate_addr)
    var fd = _accept_or_stop(listen_fd, g)
    if fd >= 0:
        _serve(fd, g, ssml_ok, msg)
        close_fd(fd)
    close_fd(listen_fd)
    return 0


def _count_terminal(events: List[SpeechEvent], done: Bool) -> Bool:
    var out = done
    for e in events:
        if e.kind == SpeechEventKind.Finished or e.kind == SpeechEventKind.Failed or e.kind == SpeechEventKind.Cancelled:
            out = True
    return out


def _event_line(e: SpeechEvent) -> String:
    var id = String(e.id.get())
    if e.kind == SpeechEventKind.VoicesChanged:
        return "ev voices_changed"
    if e.kind == SpeechEventKind.Started:
        return "ev started " + id
    if e.kind == SpeechEventKind.Word:
        return "ev word " + id + " " + String(e.start) + " " + String(e.end)
    if e.kind == SpeechEventKind.Sentence:
        return "ev sentence " + id + " " + String(e.start) + " " + String(e.end)
    if e.kind == SpeechEventKind.Paused:
        return "ev paused " + id
    if e.kind == SpeechEventKind.Resumed:
        return "ev resumed " + id
    if e.kind == SpeechEventKind.Finished:
        return "ev finished " + id
    if e.kind == SpeechEventKind.Cancelled:
        return "ev cancelled " + id
    return "ev failed " + id + " " + String(e.error.kind.tag()) + " " + e.error.msg


def run_scenario(name: String, ssml_ok: Bool, msg: Int, text: String, opts: SpeechOptions) raises:
    print("scenario " + name)
    var path = "/tmp/rune-golden-linux-" + String(Int(external_call["getpid", Int32]())) + "-" + name + ".sock"
    unlink_path(path)
    var listen_fd = listen_unix(path)
    if listen_fd < 0:
        raise Error("mock daemon could not listen")
    var gate = unsafe_alloc[Gate](1)
    gate.unsafe_write(Gate())
    var gate_addr = Int(gate)
    var fd = listen_fd
    var ok = ssml_ok
    var m = msg

    def job() raises {var gate_addr, var fd, var ok, var m} -> Int:
        return _session(gate_addr, fd, ok, m)

    var handle = spawn_job(job)

    var speech = Speech[LinuxBackend](LinuxBackend.with_endpoint(SsipEndpoint.unix(path), 2000))
    print("avail " + ("true" if speech.is_available() else "false"))
    for v in speech.voices():
        print("voice " + v.id + " " + v.language + " " + ("true" if v.is_default else "false"))
    var id = speech.speak(text, opts)
    print("id " + String(id.get()))

    var waited = 0
    var done = False
    while not done and waited < WAIT_BUDGET_MS:
        var ob = List[SpeechEvent]()
        speech.engine.backend.pump(ob)
        for e in ob:
            speech.deliver(e)
        var events = speech.take_events()
        for e in events:
            print(_event_line(e))
        done = _count_terminal(events, done)
        if not done:
            sleep_ns(5_000_000)
            waited += 5

    gate[].m.lock()
    var lines = gate[].log.copy()
    gate[].m.unlock()
    for l in lines:
        print(l)

    speech.shutdown()
    gate[].m.lock()
    gate[].stop = True
    gate[].m.unlock()
    var joined = handle^.join()
    gate.unsafe_deinit_pointee()
    gate.unsafe_free()
    unlink_path(path)
    if not joined.ok:
        raise Error("mock daemon failed: " + joined.error)


def main() raises:
    run_scenario("round", True, 99, "Hello world", SpeechOptions().with_voice("MockVoice").with_rate(1.25))
    run_scenario("ssml_reject", False, 11, ".leading & <tag>", SpeechOptions())
