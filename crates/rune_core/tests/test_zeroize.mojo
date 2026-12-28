# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/zeroize.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the four inline tests of zeroize.rs, with these gaps (marked in each test):
# - spare-capacity checks (upstream reads Vec/String spare bytes): not portable, List hides spare.
# - drop/clone counters (upstream Rc<Cell>): no shared counters in Mojo 1.3 without closures.
# - Option<T>, char, and generic array/Vec impls: no trait conformance for builtins (see zeroize.mojo).
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.zeroize import (
    Zeroize, Zeroizing, zeroize_bytes, zeroize_range, zeroize_scalar_int,
    zeroize_scalar_u8, zeroize_scalar_bool,
)


struct SecretBytes(Zeroize):
    var data: List[UInt8]

    def __init__(out self, var data: List[UInt8]):
        self.data = data^

    def zeroize(mut self):
        zeroize_bytes(self.data)


def _bytes_of(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(v)
    return out^


def test_slices_arrays_and_scalars() raises:
    # Upstream: buf[1..24].zeroize() on a 25-byte array with 0xAA at both ends.
    var buf = _bytes_of(25, 0xAA)
    zeroize_range(buf, 1, 24)
    assert_equal(buf[0], 0xAA)
    assert_equal(buf[24], 0xAA)
    for i in range(1, 24):
        assert_equal(buf[i], 0)
    # Empty slice: no-op.
    var empty = List[UInt8]()
    zeroize_range(empty, 0, 0)
    assert_equal(len(empty), 0)
    # Scalars.
    var a = 5
    zeroize_scalar_int(a)
    assert_equal(a, 0)
    var b: UInt8 = 9
    zeroize_scalar_u8(b)
    assert_equal(b, 0)
    var c = True
    zeroize_scalar_bool(c)
    assert_false(c)
    # Not ported: upstream fixed arrays [u8; 32] and [u64; 8] and signed ints i8..i128, char,
    # Option<T> (no trait conformance for builtins in Mojo 1.3; see zeroize.mojo).


def test_heap_buffers_and_spare_capacity() raises:
    # Ported: the zeroed-length and clear behaviour of heap buffers.
    var v = _bytes_of(41, 0x5A)
    zeroize_bytes(v)
    assert_equal(len(v), 0)
    var empty = List[UInt8]()
    zeroize_bytes(empty)
    assert_equal(len(empty), 0)
    # Not ported: upstream check_spare reads the spare capacity bytes after zeroize. List does
    # not expose spare capacity, so the zero-spare assertions cannot be made here.


def test_zeroizing_wrapper() raises:
    # Ported: zeroize through the wrapper and the drop path (drop runs without error).
    var wrapped = Zeroizing(SecretBytes(_bytes_of(4, 0x77)))
    wrapped.zeroize()
    assert_equal(len(wrapped.inner.data), 0)
    # Not ported: upstream counts Spy zeroize calls on drop (needs shared Rc<Cell> counters).


def test_zeroizing_debug_redacts_and_clone_from_zeroizes() raises:
    # Ported: Debug redaction via __repr__ does not leak the payload.
    var secret = Zeroizing(SecretBytes(_bytes_of(3, 0x41)))
    var dbg = secret.__repr__()
    assert_equal(dbg, "Zeroizing { .. }")
    assert_false("A" in dbg)
    # Not ported: Clone and clone_from (Mojo structs are not Clone here) and the Probe check
    # that clone_from zeroizes the destination before copying (needs shared counters).


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
