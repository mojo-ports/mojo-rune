# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/dev/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of the 3 inline tests of rune-cli/src/dev/state.rs (`#[cfg(test)] mod tests`).

Thread rule: the Rust fake app runs on its own thread. Here the test performs the client steps in
order on the same thread: the fake app's `OK` reply is written before the save request, and the
state file is written before the request too. The `SAVE` line is read back afterwards, which checks
the same protocol bytes. Accept-loop waits are dropped: the handoff drains pending connections
itself on each request."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.os.path import isdir
from std.pathlib import Path
from std.time import perf_counter_ns
from rune_unix.fd import OwnedFd, read, write
from rune_http.http_tcp import tcp_readable
from rune_cli.dev.state import DevStateHandoff, connect_loopback, new_with_path, read_control_line_fd

comptime SEC: Int = 1_000_000_000


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _send(fd: Int32, s: String) raises:
    _ = write(fd, _bytes_of(s))


def _await_pending(handoff: DevStateHandoff):
    """Waits until a connection is queued on the listener (the Rust test's accept wait loop)."""
    try:
        _ = tcp_readable(handoff.listener.raw(), 2000)
    except:
        pass


def _read_count(fd: Int32) -> Int:
    """Bytes read into a one-byte buffer, or -1 on EOF or error."""
    var buf = List[UInt8](length=1, fill=0)
    try:
        return read(fd, buf)
    except:
        return -1


def _read_line(fd: Int32, budget_ns: Int) raises -> String:
    var line = read_control_line_fd(fd, 4096, Int(perf_counter_ns()), budget_ns)
    return line.value()


def test_handoff_returns_immediately_without_clients_and_completes_save_handshake() raises:
    var handoff = new_with_path(Optional[String]())
    var state_file = handoff.state_file
    var dir = handoff.owned_dir
    assert_true(isdir(dir))
    assert_true(handoff.control_addr.startswith("127.0.0.1:"))

    # No connected app returns false immediately.
    assert_false(handoff.request_save_with_timeout(200_000_000))

    # The fake app answers OK (sent before the request, see module doc), and the snapshot is written.
    var client = connect_loopback(handoff.control_port)
    _await_pending(handoff)
    _send(client.raw(), "OK\n")
    Path(state_file).write_text("saved-state")

    assert_true(handoff.request_save_with_timeout(2 * SEC))
    assert_equal(_read_line(client.raw(), 2 * SEC), "SAVE\n")
    client.close()
    assert_equal(Path(state_file).read_text(), "saved-state")

    handoff.close()
    assert_false(isdir(dir))


def test_handoff_times_out_cleanly_when_client_does_not_reply() raises:
    var handoff = new_with_path(Optional[String]())
    var stuck = connect_loopback(handoff.control_port)
    _await_pending(handoff)
    assert_false(handoff.request_save_with_timeout(50_000_000))
    stuck.close()
    handoff.close()


def test_handoff_handles_max_timeout_and_rejects_oversized_unterminated_reply() raises:
    var handoff = new_with_path(Optional[String]())

    # `Duration::MAX` (Int max here) must not overflow the elapsed-time computation.
    var ok_app = connect_loopback(handoff.control_port)
    _await_pending(handoff)
    _send(ok_app.raw(), "OK\n")
    assert_true(handoff.request_save_with_timeout(9223372036854775807))
    assert_equal(_read_line(ok_app.raw(), 2 * SEC), "SAVE\n")
    ok_app.close()

    # An oversized unterminated reply is rejected: "OK" plus spaces past the 4096-byte line cap.
    var oversized = connect_loopback(handoff.control_port)
    _await_pending(handoff)
    var payload = String("OK")
    for _ in range(4096 + 66 - 2):
        payload += " "
    _send(oversized.raw(), payload)
    assert_false(handoff.request_save_with_timeout(2 * SEC))
    assert_equal(_read_line(oversized.raw(), 2 * SEC), "SAVE\n")
    # The handoff dropped the connection: no further bytes arrive.
    assert_true(_read_count(oversized.raw()) <= 0)
    oversized.close()
    handoff.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
