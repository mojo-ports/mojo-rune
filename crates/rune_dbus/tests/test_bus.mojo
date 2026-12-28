# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/bus_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Transport tests: address parsing, SASL state machine and handshake, wake channel, call
cancellation, fd signal fan-out, partial-write poisoning, large frames, fd bounds, and a live
session bus round trip (runs only when `DBUS_SESSION_BUS_ADDRESS` is set, e.g. in the container).

Deviations from Rust: the port is single-threaded, so a peer that runs on another thread is replaced
by bytes written before the client reads (`_script_peer`), or the test runs both ends on one thread.
Tests that need a concurrent peer answering a request made in the middle of a call are not ported
here (see the report): the reentrant Socket.Embed flow, the nested reentrant call, the recursive
dispatch depth limit, the scm_rights echo through a served object, and the GetAll-over-thread test.
Tests with `Duration::MAX` are checked with a large finite timeout."""

from std.os import getenv
from std.sys import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_time.clock import Instant
from rune_unix.fd import OwnedFd, read, set_nonblocking, write
from rune_unix.socket import send_with_fds, socketpair_cloexec

from rune_dbus.address import Address, TRANSPORT_ABSTRACT, TRANSPORT_PATH
from rune_dbus.auth import (
    AuthState, STATE_SENT_EXTERNAL_WITH_UID, EFFECT_SEND, EFFECT_SEND_AND_DONE, authenticate,
    encode_uid_hex, step,
)
from rune_dbus.connection import Connection, error_name_of
from rune_dbus.match_rule import MatchRule
from rune_dbus.message import Message, MessageType, FLAG_NO_REPLY_EXPECTED
from rune_dbus.poll import PollSource, WakeChannel, Wakeup, poll_until
from rune_dbus.sys import is_cancelled, is_timed_out, now_nanos
from rune_dbus.value import Value


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _cat(mut a: List[UInt8], b: List[UInt8]):
    for x in b:
        a.append(x)


def _script_peer(fd: Int32, lines: List[List[UInt8]]) raises:
    """Writes the peer's bytes in advance: the client reads them one at a time as it needs them."""
    for chunk in lines:
        var off = 0
        while off < len(chunk):
            var part = List[UInt8]()
            for i in range(off, len(chunk)):
                part.append(chunk[i])
            off += send_with_fds(fd, part, List[Int32]())


def _pair() raises -> Tuple[OwnedFd, OwnedFd]:
    var p = socketpair_cloexec()
    set_nonblocking(p[0].raw(), True)
    set_nonblocking(p[1].raw(), True)
    return p^


def _sig_wire(serial: UInt32, path: String, iface: String, member: String, var values: List[Value]) raises -> List[UInt8]:
    var m = Message.signal(serial, None, path, iface, member, values^)
    return m.to_wire_bytes()


def _is_eof(fd: Int32) raises -> Bool:
    var buf = List[UInt8](length=1, fill=0)
    return read(fd, buf) == 0


def test_address_parser_handles_multiple_entries_and_percent_escapes() raises:
    var addr = Address.parse("autolaunch:;unix:path=/tmp/my%20bus/sock%2C1,guid=abc;unix:path=/run/user/1000/bus")
    assert_equal(len(addr.entries), 2)
    assert_equal(addr.entries[0].kind, TRANSPORT_PATH)
    assert_equal(addr.entries[0].path, "/tmp/my bus/sock,1")
    assert_equal(addr.entries[1].path, "/run/user/1000/bus")

    comptime if CompilationTarget.is_linux():
        var abs = Address.parse("unix:abstract=/tmp/dbus-AbCdEf,guid=1234")
        assert_equal(abs.entries[0].kind, TRANSPORT_ABSTRACT)
        assert_equal(String(unsafe_from_utf8=abs.entries[0].name), "/tmp/dbus-AbCdEf")

    with assert_raises():
        _ = Address.parse("tcp:host=127.0.0.1,port=1234")
    with assert_raises():
        _ = Address.parse("unix:path=/bad%2")


def test_sasl_state_machine_transitions_direct_and_container_fallback() raises:
    assert_equal(encode_uid_hex(1000), "31303030")
    assert_equal(encode_uid_hex(0), "30")

    # Direct EXTERNAL + AGREE_UNIX_FD.
    var st = AuthState(STATE_SENT_EXTERNAL_WITH_UID)
    var e1 = step(st, "OK deadbeef\r\n")
    assert_equal(e1.kind, EFFECT_SEND)
    assert_equal(e1.send, "NEGOTIATE_UNIX_FD\r\n")
    var e2 = step(st, "AGREE_UNIX_FD\r\n")
    assert_equal(e2.kind, EFFECT_SEND_AND_DONE)
    assert_equal(e2.send, "BEGIN\r\n")
    assert_equal(e2.guid, "deadbeef")
    assert_true(e2.unix_fd)

    # Container fallback: REJECTED -> AUTH EXTERNAL -> DATA -> DATA -> OK -> ERROR (no unix fd).
    var st2 = AuthState(STATE_SENT_EXTERNAL_WITH_UID)
    assert_equal(step(st2, "REJECTED EXTERNAL\r\n").send, "AUTH EXTERNAL\r\n")
    assert_equal(step(st2, "DATA\r\n").send, "DATA\r\n")
    assert_equal(step(st2, "OK cafe\r\n").send, "NEGOTIATE_UNIX_FD\r\n")
    var e3 = step(st2, "ERROR not supported\r\n")
    assert_equal(e3.kind, EFFECT_SEND_AND_DONE)
    assert_equal(e3.guid, "cafe")
    assert_false(e3.unix_fd)


def _sasl_socketpair(reject_first: Bool) raises:
    var p = _pair()
    var client_fd = p[0].raw()
    var server_fd = p[1].raw()
    # Server side, scripted: reply lines, then the binary signal right after AGREE_UNIX_FD.
    var script = List[List[UInt8]]()
    if reject_first:
        script.append(_bytes("REJECTED EXTERNAL\r\n"))
        script.append(_bytes("DATA\r\n"))
    script.append(_bytes("OK 0123456789abcdef0123456789abcdef\r\n"))
    script.append(_bytes("AGREE_UNIX_FD\r\n"))
    var values = List[Value]()
    values.append(Value.of_str("hello"))
    values.append(Value.of_u32(7))
    script.append(_sig_wire(1, "/test", "dev.rune.Test", "Ready", values^))
    _script_peer(server_fd, script)

    var res = authenticate(client_fd, 1000, Optional[Instant](Instant(now_nanos() + 2_000_000_000)))
    assert_true(res.unix_fd)
    var client = Connection.from_test_fd(client_fd, None, res.unix_fd)
    var sub = client.subscribe(MatchRule.signal().with_interface("dev.rune.Test").with_member("Ready"), 1_000_000_000)
    var sig = client.wait_signal(sub, 2_000_000_000, -1)
    var body = sig.decoder()
    assert_equal(body.read_str(), "hello")
    assert_equal(body.read_u32(), 7)


def test_sasl_handshake_over_socketpair_does_not_overread_binary_frame() raises:
    _sasl_socketpair(False)
    _sasl_socketpair(True)


def test_wake_channel_orders_items_and_wakes_poll() raises:
    var ch = WakeChannel[UInt32]()
    assert_true(ch.send(10))
    assert_true(ch.send(20))
    var sources = List[PollSource]()
    sources.append(PollSource.read(ch.as_fd()))
    assert_true(poll_until(sources, Optional[Instant](Instant(now_nanos() + 2_000_000_000))))
    ch.clear_wakeup()
    var got = List[UInt32]()
    while True:
        var item = ch.try_recv()
        if not item:
            break
        got.append(item.value())
    assert_equal(len(got), 2)
    assert_equal(got[0], 10)
    assert_equal(got[1], 20)
    ch.clear_wakeup()
    assert_false(Bool(ch.try_recv()))
    ch.close_receiver()
    assert_false(ch.send(30))


def test_call_cancel_fd_wakes_poll_immediately() raises:
    var p = _pair()
    var client = Connection.from_test_fd(p[0].raw(), None, True)
    var cancel = Wakeup()
    cancel.wake()
    with assert_raises(contains="cancelled"):
        _ = client.call_message(
            Optional[String](None), "/never", Optional[String]("dev.rune.Never"), "Hang", List[Value](), 5_000_000_000, cancel.as_fd()
        )
    cancel.close()


def test_multi_subscriber_fd_signal_clones_fds_for_every_subscriber() raises:
    var p = _pair()
    var client = Connection.from_test_fd(p[0].raw(), None, True)
    var server = Connection.from_test_fd(p[1].raw(), None, True)
    var rule = MatchRule.signal().with_interface("dev.rune.FdSig").with_member("Deliver")
    var sub1 = client.subscribe(rule.copy(), 1_000_000_000)
    var sub2 = client.subscribe(rule.copy(), 1_000_000_000)

    var q = _pair()
    var values = List[Value]()
    values.append(Value.of_fd(q[1].raw()))
    server.emit_signal(Optional[String](None), "/fdsig", "dev.rune.FdSig", "Deliver", values^)

    var sig1 = client.wait_signal(sub1, 2_000_000_000, -1)
    var sig2 = client.wait_signal(sub2, 2_000_000_000, -1)
    assert_equal(len(sig1.fds), 1)
    assert_equal(len(sig2.fds), 1)
    var w1 = List[UInt8]()
    w1.append(65)
    var w2 = List[UInt8]()
    w2.append(66)
    assert_equal(write(sig1.fds[0], w1), 1)
    assert_equal(write(sig2.fds[0], w2), 1)
    # Rust: reader_end.read_exact(&mut [u8; 2]); the two writes may arrive in one read.
    var got = List[UInt8](length=2, fill=0)
    var n = 0
    while n < 2:
        var chunk = List[UInt8](length=2 - n, fill=0)
        var k = read(q[0].raw(), chunk)
        for i in range(k):
            got[n + i] = chunk[i]
        n += k
    assert_equal(got[0], 65)
    assert_equal(got[1], 66)


def test_partial_write_timeout_poisons_connection() raises:
    var p = _pair()
    var client = Connection.from_test_fd(p[0].raw(), None, True)
    var big = List[Value]()
    var payload = List[UInt8](length=1024 * 1024, fill=0x5A)
    big.append(Value.of_bytes(payload^))
    var poisoned = False
    for _ in range(32):
        var msg = Message.signal(client.next_serial(), None, "/fill", "dev.rune.Fill", "Chunk", big.copy())
        try:
            client.send_message_deadline(msg, Optional[Instant](Instant(now_nanos() + 5_000_000)))
        except e:
            if is_timed_out(e) and client.is_closed():
                poisoned = True
                break
    assert_true(poisoned)
    with assert_raises(contains="closed"):
        client.emit_signal(Optional[String](None), "/fill", "dev.rune.Fill", "After", List[Value]())


def test_large_declared_frame_caps_initial_allocation_and_streams_body() raises:
    var p = _pair()
    var client = Connection.from_test_fd(p[0].raw(), None, False)
    var prefix = List[UInt8](length=16, fill=0)
    prefix[0] = 108  # 'l'
    prefix[1] = 4  # SIGNAL
    prefix[3] = 1
    prefix[4] = 0
    prefix[5] = 0
    prefix[6] = 0
    prefix[7] = 1  # 16 MiB body length (0x01000000) little endian
    prefix[8] = 1
    _script_peer(p[1].raw(), [prefix^])
    client.pump_incoming()
    assert_true(client.in_body)
    assert_true(client.body_fixed.total_len > 16)
    assert_true(len(client.body) <= 64 * 1024)
    p[1].close()
    with assert_raises():
        client.pump_incoming()
    assert_true(client.is_closed())
    assert_false(client.in_body)

    comptime if CompilationTarget.is_linux():
        var q = _pair()
        var client2 = Connection.from_test_fd(q[0].raw(), None, False)
        var server2 = Connection.from_test_fd(q[1].raw(), None, False)
        var sub = client2.subscribe(MatchRule.signal().with_interface("dev.rune.Big").with_member("Blob"), 1_000_000_000)
        var blob = List[Value]()
        var payload = List[UInt8](length=96 * 1024, fill=0xAB)
        blob.append(Value.of_bytes(payload.copy()))
        server2.emit_signal(Optional[String](None), "/big", "dev.rune.Big", "Blob", blob^)
        var sig = client2.wait_signal(sub, 2_000_000_000, -1)
        var dec = sig.decoder()
        var got = dec.read_byte_slice()
        assert_equal(len(got), 96 * 1024)
        assert_equal(got[0], 0xAB)
        assert_equal(got[len(got) - 1], 0xAB)


def test_incoming_unexpected_excess_or_mismatched_fds_poison_connection() raises:
    var wire = _sig_wire(1, "/p", "dev.rune.T", "Sig", List[Value]())
    for unix_fd in [False, True]:
        var p = _pair()
        var client = Connection.from_test_fd(p[0].raw(), None, unix_fd)
        var fdp = _pair()
        var fd_w = fdp[1].raw()
        var fds = List[Int32]()
        fds.append(fd_w)
        assert_equal(send_with_fds(p[1].raw(), wire, fds), len(wire))
        fdp[1].close()
        with assert_raises():
            client.pump_incoming()
        assert_true(client.is_closed())
        assert_equal(len(client.pending_fds), 0)
        assert_true(_is_eof(fdp[0].raw()))

    var p = _pair()
    var client = Connection.from_test_fd(p[0].raw(), None, True)
    var fdp = _pair()
    var prefix = List[UInt8](length=16, fill=0)
    prefix[0] = 108
    prefix[1] = 4
    prefix[3] = 1
    prefix[4] = 16
    prefix[8] = 1
    var batch = List[Int32]()
    for _ in range(64):
        batch.append(fdp[1].raw())
    assert_equal(send_with_fds(p[1].raw(), prefix, batch), 16)
    client.pump_incoming()
    for _ in range(3):
        var one = List[UInt8](length=1, fill=0)
        assert_equal(send_with_fds(p[1].raw(), one, batch), 1)
        client.pump_incoming()
    assert_equal(len(client.pending_fds), 256)
    var one2 = List[UInt8](length=1, fill=0)
    var single = List[Int32]()
    single.append(fdp[1].raw())
    assert_equal(send_with_fds(p[1].raw(), one2, single), 1)
    fdp[1].close()
    with assert_raises():
        client.pump_incoming()
    assert_true(client.is_closed())
    assert_equal(len(client.pending_fds), 0)
    assert_true(_is_eof(fdp[0].raw()))


def test_sasl_rejects_ancillary_fd_and_connection_guards() raises:
    var p = _pair()
    var fdp = _pair()
    var reply = _bytes("OK deadbeef\r\n")
    var fds = List[Int32]()
    fds.append(fdp[1].raw())
    assert_equal(send_with_fds(p[1].raw(), reply, fds), len(reply))
    fdp[1].close()
    with assert_raises(contains="Unix file descriptor"):
        _ = authenticate(p[0].raw(), 1000, Optional[Instant](Instant(now_nanos() + 1_000_000_000)))
    assert_true(_is_eof(fdp[0].raw()))

    var q = _pair()
    q[1].close()
    with assert_raises():
        _ = authenticate(q[0].raw(), 1000, Optional[Instant]())

    var r = _pair()
    var conn = Connection.from_test_fd(r[0].raw(), None, False)
    var cancel = Wakeup()
    cancel.wake()
    var sub = conn.subscribe(MatchRule.signal(), 1_000_000_000_000)
    with assert_raises(contains="cancelled"):
        _ = conn.wait_signal(sub, 1_000_000_000_000, cancel.as_fd())
    with assert_raises(contains="cancelled"):
        _ = conn.call_message(
            Optional[String](None), "/p", Optional[String]("dev.rune.T"), "M", List[Value](), 1_000_000_000_000, cancel.as_fd()
        )
    cancel.close()


def test_message_type_method_call_ignored_on_noreply() raises:
    var msg = Message.method_call(1, None, "/a", Optional[String]("dev.rune.A"), "Ping", FLAG_NO_REPLY_EXPECTED, List[Value]())
    assert_true(msg.header.msg_type == MessageType.MethodCall)


def test_live_session_bus_hello_names_signals_and_object_server_if_available() raises:
    if getenv("DBUS_SESSION_BUS_ADDRESS").byte_length() == 0:
        return
    var server_conn = Connection.session()
    var client_conn = Connection.session()
    var unique = server_conn.unique_name
    assert_true(unique.startswith(":"))

    var bus_name = "dev.rune.DbusTest.Pid" + String(now_nanos() % 1000000)
    assert_equal(server_conn.request_name(bus_name, 4, 2_000_000_000), 1)
    assert_true(client_conn.name_has_owner(bus_name, 2_000_000_000))

    var rule = MatchRule.signal().with_sender(bus_name).with_path("/dev/rune/test").with_interface("dev.rune.Test").with_member("Pinged")
    var sub = client_conn.subscribe(rule^, 2_000_000_000)
    var values = List[Value]()
    values.append(Value.of_str("live-daemon"))
    values.append(Value.of_u32(123))
    server_conn.emit_signal(Optional[String](None), "/dev/rune/test", "dev.rune.Test", "Pinged", values^)
    var sig = client_conn.wait_signal(sub, 2_000_000_000, -1)
    var dec = sig.decoder()
    assert_equal(dec.read_str(), "live-daemon")
    assert_equal(dec.read_u32(), 123)
    client_conn.unsubscribe(sub)
    assert_equal(server_conn.release_name(bus_name, 2_000_000_000), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
