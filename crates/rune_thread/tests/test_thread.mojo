# Tests for rune_thread (no upstream file). Concurrency tests are property tests.
from std.atomic import Atomic
from std.memory.alloc import unsafe_alloc
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_not_equal
from rune_thread.global_state import Global
from rune_thread.job import ThreadHandle, spawn_job, spawn_with_stack
from rune_thread.key import ThreadKey, sleep_ns
from rune_thread.sync import Condvar, Mutex, Once
from rune_thread.thread import addr_of, current_id

comptime N = 8


struct Shared(Movable):
    var m: Mutex
    var cv: Condvar
    var plain: Int  # guarded by m
    var done: Int  # guarded by m
    var flag: Int  # guarded by m

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.plain = 0
        self.done = 0
        self.flag = 0

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.plain = move.plain
        self.done = move.done
        self.flag = move.flag


def new_shared() -> Pointer[Shared, MutUntrackedOrigin]:
    var p = unsafe_alloc[Shared](1)
    p.unsafe_write(Shared())
    return p


def free_shared(p: Pointer[Shared, MutUntrackedOrigin]):
    p.unsafe_deinit_pointee()
    p.unsafe_free()


struct Counter(Defaultable, Movable):
    var n: Atomic[Int]

    def __init__(out self):
        self.n = Atomic[Int](0)

    def __init__(out self, *, deinit move: Self):
        self.n = Atomic[Int](move.n.load())


comptime Hits = Global["rune_thread.test.hits", Counter]


def test_mutex_counter_and_join_sums() raises:
    var sh = new_shared()
    var shared_addr = Int(sh)
    _ = Hits.get()  # rule G1: first touch on the main thread
    var handles = List[ThreadHandle](capacity=N)  # no main-thread Mojo-heap reallocation while jobs run
    for i in range(N):
        var me = i
        def job() raises {var me, var shared_addr} -> Int:
            var s = Pointer[Shared, MutUntrackedOrigin](unsafe_from_address=shared_addr)
            _ = Hits.get()[].n.fetch_add(1)
            # Every Mojo-heap allocation and free in the job runs under `m`. The Mojo allocator
            # (tcmalloc in the runtime library) is not intercepted by TSan on macOS, so a block
            # freed by one worker and reused by another is ordered for TSan only through `m`.
            var names = List[String]()
            for j in range(1000):
                s[].m.lock()
                s[].plain += 1
                if j % 100 == 0:
                    names.append(String(me) + ":" + String(j))
                s[].m.unlock()
            s[].m.lock()
            var count = len(names)
            _ = names^  # frees the buffer while `m` is held
            s[].done += 1
            s[].cv.notify_all()
            s[].m.unlock()
            return me + count
        handles.append(spawn_job(job))
    sh[].m.lock()
    while sh[].done < N:
        sh[].cv.wait(sh[].m)
    sh[].m.unlock()
    var total = 0
    for _ in range(N):
        var r = handles.pop().join()
        assert_true(r.ok)
        total += r.value
    assert_equal(sh[].plain, N * 1000)
    assert_equal(total, 28 + N * 10)
    assert_equal(Hits.get()[].n.load(), N)
    free_shared(sh)


def test_raise_in_job_is_caught() raises:
    var tag = String("boom ") + String(42)
    def job() raises {var tag} -> Int:
        if len(tag.as_bytes()) > 0:
            raise Error(tag)
        return 1
    var r = spawn_job(job).join()
    assert_false(r.ok)
    assert_equal(r.error, "boom 42")


def test_condvar_handoff() raises:
    var sh = new_shared()
    var shared_addr = Int(sh)
    def job() raises {var shared_addr} -> Int:
        var s = Pointer[Shared, MutUntrackedOrigin](unsafe_from_address=shared_addr)
        sleep_ns(20_000_000)
        s[].m.lock()
        s[].flag = 7
        s[].cv.notify_one()
        s[].m.unlock()
        return 5
    var h = spawn_job(job)
    sh[].m.lock()
    while sh[].flag == 0:
        sh[].cv.wait(sh[].m)
    var seen = sh[].flag
    sh[].m.unlock()
    assert_equal(seen, 7)
    assert_equal(h^.join().value, 5)
    free_shared(sh)


def test_wait_timeout() raises:
    var sh = new_shared()
    sh[].m.lock()
    assert_true(sh[].cv.wait_timeout(sh[].m, 10_000_000))  # nobody notifies: timed out
    sh[].m.unlock()
    var shared_addr = Int(sh)
    def job() raises {var shared_addr} -> Int:
        var s = Pointer[Shared, MutUntrackedOrigin](unsafe_from_address=shared_addr)
        sleep_ns(20_000_000)
        s[].m.lock()
        s[].flag = 1
        s[].cv.notify_all()
        s[].m.unlock()
        return 0
    var h = spawn_job(job)
    var timed_out = False
    sh[].m.lock()
    while sh[].flag == 0:
        timed_out = sh[].cv.wait_timeout(sh[].m, 5_000_000_000)
        if timed_out:
            break
    sh[].m.unlock()
    assert_false(timed_out)
    assert_equal(sh[].flag, 1)
    _ = h^.join()
    free_shared(sh)


def depth(n: Int) -> Int:
    if n == 0:
        return 0
    return 1 + depth(n - 1)


def test_stack_512k_recursion() raises:
    def job() raises -> Int:
        return depth(2000)
    var r = spawn_with_stack(512 * 1024, job).join()
    assert_true(r.ok)
    assert_equal(r.value, 2000)


def test_thread_key_isolation() raises:
    var key = ThreadKey[Int]()
    assert_false(key.is_set())
    key.set(111)
    var key_addr = addr_of(Pointer(to=key))
    def job() raises {var key_addr} -> Int:
        var k = Pointer[ThreadKey[Int], MutUntrackedOrigin](unsafe_from_address=key_addr)
        var before = 1000 if k[].is_set() else 0
        k[].set(222)
        return before + k[].get().value()[]
    var r = spawn_job(job).join()
    assert_true(r.ok)
    assert_equal(r.value, 222)  # fresh thread saw no value
    assert_equal(key.get().value()[], 111)  # main slot untouched


def test_current_id_and_once() raises:
    var me = current_id()
    var shared_addr = me
    def job() raises {var shared_addr} -> Int:
        return 1 if current_id() != shared_addr else 0
    assert_equal(spawn_job(job).join().value, 1)
    var once = Once()
    var cnt = Counter()
    var cp = addr_of(Pointer(to=cnt))
    def bump() {var cp}:
        _ = Pointer[Counter, MutUntrackedOrigin](unsafe_from_address=cp)[].n.fetch_add(1)
    once.call_once(bump)
    once.call_once(bump)
    assert_equal(cnt.n.load(), 1)
    assert_true(once.is_completed())


def test_try_lock() raises:
    var m = Mutex()
    assert_true(m.try_lock())
    assert_false(m.try_lock())
    m.unlock()
    assert_true(m.try_lock())
    m.unlock()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
