# Tests for rune_thread.signal (no upstream file): the payload-free sync_channel stand-in.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_thread.job import spawn_job
from rune_thread.key import sleep_ns
from rune_thread.signal import Signal, monotonic_ns


def test_send_then_recv_counts_messages() raises:
    var s = Signal()
    assert_false(s.try_recv())
    s.send()
    s.send()
    assert_true(s.try_recv())
    assert_true(s.recv_timeout(1_000_000))
    assert_false(s.try_recv())


def test_recv_timeout_expires_without_a_message() raises:
    var s = Signal()
    var t0 = monotonic_ns()
    assert_false(s.recv_timeout(20_000_000))
    assert_true(monotonic_ns() - t0 >= 20_000_000)


def test_ping_pong_orders_two_threads() raises:
    var ping = Signal()
    var pong = Signal()
    var ping_addr = Int(Pointer(to=ping))
    var pong_addr = Int(Pointer(to=pong))

    def job() raises {var ping_addr, var pong_addr} -> Int:
        var p = Pointer[Signal, MutUntrackedOrigin](unsafe_from_address=ping_addr)
        var q = Pointer[Signal, MutUntrackedOrigin](unsafe_from_address=pong_addr)
        if not p[].recv_timeout(5_000_000_000):
            raise Error("no ping")
        sleep_ns(5_000_000)
        q[].send()
        return 1

    var h = spawn_job(job)
    ping.send()
    assert_true(pong.recv_timeout(5_000_000_000))
    var r = h^.join()
    assert_true(r.ok)
    assert_equal(r.value, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
