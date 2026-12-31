# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/store/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Log rotation and atomic JSON tests for the record store.

Not ported (reason: threads, lock waits, the writer): TempDir-backed writer snapshots and
incident hooks, the burst tests (they drive `Writer`), the replacement and lock-cancel tests
(they spawn a thread or wait on `flock`), the recorder start/shutdown tests, the allocation
delta test (it needs a spawned thread and a counting allocator), and the ignored benchmark.
"""
from std.ffi import external_call
from std.testing import TestSuite, assert_true, assert_equal
from rune_core.fs import create_dir_all, write_atomic
from rune_json.value import Value
from rune_perf.store.mod import Log, atomic_json, is_memory_line


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _exists(path: String) -> Bool:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), 0, 0
    )
    _ = cp^
    if fd < 0:
        return False
    _ = external_call["close", Int32, Int32](fd)
    return True


def _read_bytes(path: String) raises -> List[UInt8]:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), 0, 0
    )
    _ = cp^
    if fd < 0:
        raise Error("cannot open " + path)
    var size = Int(external_call["lseek", Int, Int32, Int, Int32](fd, 0, 2))
    _ = external_call["lseek", Int, Int32, Int, Int32](fd, 0, 0)
    var buf = List[UInt8](length=size, fill=0)
    var got = 0
    while got < size:
        var r = external_call["read", Int, Int32, Int, Int](fd, Int(buf.unsafe_ptr()) + got, size - got)
        if r <= 0:
            break
        got += r
    _ = external_call["close", Int32, Int32](fd)
    return buf^


def _temp_dir() -> String:
    var pid = Int(external_call["getpid", Int32]())
    var path = "/tmp/rune-perf-store-test-" + String(pid)
    create_dir_all(path)
    return path


def _cleanup(dir: String) raises:
    for name in ["perf.log", "perf.log.1", "big.json", "perf.json"]:
        var p = dir + "/" + name
        if _exists(p):
            _ = external_call["unlink", Int32, Int](Int(_cstr(p).unsafe_ptr()))
    _ = external_call["rmdir", Int32, Int](Int(_cstr(dir).unsafe_ptr()))


def _seq_line(n: Int) -> Value:
    var keys = List[String]()
    keys.append("seq")
    var items = List[Value]()
    items.append(Value.uint(UInt64(n)))
    return Value.object(keys^, items^)


def _json_line_count(bytes: List[UInt8]) -> Int:
    """Counts newline-terminated lines that start with '{' and end with '}'."""
    var count = 0
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 10:
            if i > start and bytes[start] == 123 and bytes[i - 1] == 125:
                count += 1
            start = i + 1
    return count


def test_log_rotates_and_each_file_stays_within_limit() raises:
    var dir = _temp_dir()
    var log = Log(dir, 128)
    for n in range(50):
        log.append(_seq_line(n))
    log.close()
    for name in ["perf.log", "perf.log.1"]:
        var bytes = _read_bytes(dir + "/" + name)
        assert_true(len(bytes) <= 128)
        assert_true(len(bytes) == 0 or _json_line_count(bytes) > 0)
    _cleanup(dir)


def test_stale_size_rotates_before_write() raises:
    var dir = _temp_dir()
    var log = Log(dir, 128)
    log.append(_seq_line(0))
    log.close()
    # Simulate a prior partial write: the file is nearly full, but this Log's size says zero.
    var spaces = List[UInt8](length=125, fill=32)
    write_atomic(dir + "/perf.log", spaces)
    log.size = 0
    log.append(_seq_line(51))
    log.close()
    assert_true(len(_read_bytes(dir + "/perf.log")) <= 128)
    assert_equal(len(_read_bytes(dir + "/perf.log.1")), 125)
    _cleanup(dir)


def test_log_refuses_a_record_over_the_limit() raises:
    var dir = _temp_dir()
    var log = Log(dir, 4)
    var refused = False
    try:
        log.append(_seq_line(1))
    except e:
        refused = True
    assert_true(refused)
    log.close()
    _cleanup(dir)


def test_atomic_json_refuses_oversize_and_writes_nothing() raises:
    var dir = _temp_dir()
    var refused = False
    try:
        atomic_json(dir, "big.json", Value.string("oversize"), 1)
    except e:
        refused = True
    assert_true(refused)
    assert_true(not _exists(dir + "/big.json"))
    atomic_json(dir, "big.json", Value.string("ok"), 64)
    assert_true(_exists(dir + "/big.json"))
    _cleanup(dir)


def test_memory_line_is_recognised_by_kind() raises:
    var keys = List[String]()
    keys.append("kind")
    var items = List[Value]()
    items.append(Value.string("memory"))
    assert_true(is_memory_line(Value.object(keys^, items^)))
    assert_true(not is_memory_line(_seq_line(1)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
