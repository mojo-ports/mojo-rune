# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/zeroize.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the four inline tests of zeroize.rs, with these gaps (marked in each test):
# - spare-capacity checks cover List[UInt8] and generic List[T] (via zeroize_list); String has no
#   capacity API in Mojo 1.3, so its spare check is not ported.
# - drop counters use ArcPointer[Int]; Clone and clone_from are not ported (Mojo has no Clone trait).
# - Option<T>, char, and fixed arrays: no trait conformance for builtins, InlineArray not importable.
from std.memory import ArcPointer
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.zeroize import (
    Zeroize, Zeroizing, zeroize_bytes, zeroize_list, zeroize_range, zeroize_scalar,
    zeroize_scalar_int, zeroize_scalar_u8, zeroize_scalar_bool,
)


struct Rec(Zeroize):
    var a: UInt64

    def __init__(out self, a: UInt64):
        self.a = a

    def zeroize(mut self):
        zeroize_scalar(self.a)


struct Spy(Zeroize):
    var hits: ArcPointer[Int]

    def __init__(out self, hits: ArcPointer[Int]):
        self.hits = hits

    def zeroize(mut self):
        self.hits[] = self.hits[] + 1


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
    # Signed and wider integer widths through the generic dtype scalar.
    var i8v: Int8 = -1
    zeroize_scalar(i8v)
    assert_equal(i8v, 0)
    var i32v: Int32 = -3
    zeroize_scalar(i32v)
    assert_equal(i32v, 0)
    var u64v: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
    zeroize_scalar(u64v)
    assert_equal(u64v, 0)
    # Not ported: upstream fixed arrays [u8; 32] and [u64; 8], char, and Option<T>
    # (no trait conformance for builtins in Mojo 1.3; see zeroize.mojo).


def test_heap_buffers_and_spare_capacity() raises:
    # Upstream check_spare: after zeroize the list is empty and every allocated byte is zero.
    var v = _bytes_of(41, 0x5A)
    var cap = v.capacity()
    assert_true(cap >= 41)
    zeroize_bytes(v)
    assert_equal(len(v), 0)
    assert_equal(v.capacity(), cap)
    var p = v.unsafe_ptr()
    for i in range(cap):
        assert_equal(p[unsafe_offset=i], 0)
    var empty = List[UInt8]()
    zeroize_bytes(empty)
    assert_equal(len(empty), 0)
    # Generic Vec<Z>: items are zeroized, then the spare capacity of 8-byte elements is scrubbed.
    var recs = List[Rec]()
    for i in range(9):
        recs.append(Rec(UInt64(i + 1) * 0x0101_0101_0101_0101))
    var rcap = recs.capacity()
    assert_true(rcap >= 9)
    zeroize_list(recs)
    assert_equal(len(recs), 0)
    assert_equal(recs.capacity(), rcap)
    var rp = recs.unsafe_ptr()
    for i in range(rcap):
        assert_equal(rp[unsafe_offset=i].a, 0)
    # Not ported: upstream String spare check (no String capacity API in Mojo 1.3).


def test_zeroizing_wrapper() raises:
    # Ported: zeroize through the wrapper and the drop path (drop runs without error).
    var wrapped = Zeroizing(SecretBytes(_bytes_of(4, 0x77)))
    wrapped.zeroize()
    assert_equal(len(wrapped.inner.data), 0)
    # Drop counter: the guard's destructor calls zeroize once more (upstream Spy count 1 then 2).
    var hits = ArcPointer[Int](0)
    _spy_guard(hits)
    assert_equal(hits[], 2)


def _spy_guard(hits: ArcPointer[Int]) raises:
    # Mojo destroys a value after its last use, so the count is read while `spy_val` is still used;
    # the destructor's zeroize then runs after this read.
    var spy_val = Zeroizing(Spy(hits))
    spy_val.zeroize()
    var seen = spy_val.inner.hits[]
    assert_equal(seen, 1)


def test_zeroizing_debug_redacts_and_clone_from_zeroizes() raises:
    # Ported: Debug redaction via __repr__ does not leak the payload.
    var secret = Zeroizing(SecretBytes(_bytes_of(3, 0x41)))
    var dbg = secret.__repr__()
    assert_equal(dbg, "Zeroizing { .. }")
    assert_false("A" in dbg)
    # Not ported: Clone and clone_from (Mojo has no Clone trait here), so the Probe check that
    # clone_from zeroizes the destination before copying and the Vec/String clone_from cases.


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
