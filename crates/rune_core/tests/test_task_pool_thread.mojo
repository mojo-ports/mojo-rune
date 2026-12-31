# Tests for the task pool thread shell (57.17b). Concurrency tests are property tests.
# Global state is touched on the main thread before any worker starts (rune_thread G1 rule).
from std.testing import TestSuite, assert_equal
from rune_thread.global_state import Global
from rune_thread.sync import Mutex
from rune_core.task.pool_thread import ThreadPool


struct Sum(Defaultable, Movable):
    var m: Mutex  # guards the fields below
    var total: Int
    var count: Int

    def __init__(out self):
        self.m = Mutex()
        self.total = 0
        self.count = 0

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.total = move.total
        self.count = move.count


comptime SumG = Global["rune_core.test.task_pool_thread.sum", Sum]


def add_payload(p: Int32):
    var s = SumG.get()
    s[].m.lock()
    s[].total += Int(p)
    s[].count += 1
    s[].m.unlock()


def test_pool_runs_every_job_once() raises:
    _ = SumG.get()
    var pool = ThreadPool(add_payload, 4)
    var n = 1000
    for i in range(n):
        pool.submit(Int32(i))
    pool.wait_idle()
    assert_equal(pool.completed(), n)
    var s = SumG.get()
    s[].m.lock()
    assert_equal(s[].count, n)
    assert_equal(s[].total, n * (n - 1) // 2)
    s[].m.unlock()
    pool^.close()


def test_close_with_no_jobs() raises:
    _ = SumG.get()
    var pool = ThreadPool(add_payload, 2)
    pool^.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
