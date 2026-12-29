# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/math/mod.rs and
# collect.rs (shared types only). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared-types tests for part 140.6.

Each listed item (MathSrcKey, MathKey, BorrowedMathKey, the MathSrcRef and MathKeyRef key views,
math_key_eq, waiting_bytes, merge_waiting and the constants) is checked against the Rust printer in
golden/shared_types_140_6/ (diff 0). The cases here are the fixed points of that comparison.

Not ported here (each needs a later part of 140, so it stays in that part's file):
- CACHE and notify_clients (Mutex static; need MathCache, part 140.7 and 140.8).
- enqueue_reload (a sandbox thread, part 140.9).

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_kit_core/tests/test_shared_types_140_6.mojo
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_kit_core.math.shared_types_140_6 import (
    MAX_WAITING, MAX_INPUT_BYTES, MAX_WAITING_PER_ROW, MAX_WAITING_BYTES_PER_ROW, TEXTSTYLE_PREFIX,
    MathSrcKey, MathKey, BorrowedMathKey, math_key_eq, waiting_bytes, merge_waiting,
)


def test_constants() raises:
    assert_equal(MAX_WAITING, 1024)
    assert_equal(MAX_INPUT_BYTES, 16 * 1024)
    assert_equal(MAX_WAITING_PER_ROW, 256)
    assert_equal(MAX_WAITING_BYTES_PER_ROW, 64 * 1024)
    assert_equal(TEXTSTYLE_PREFIX, "\\textstyle ")


def test_src_key_order_is_src_then_display() raises:
    var a_false = MathSrcKey("a", False)
    var a_true = MathSrcKey("a", True)
    var b_false = MathSrcKey("b", False)
    assert_true(a_false.lt(a_true))
    assert_false(a_true.lt(a_false))
    assert_true(a_true.lt(b_false))
    assert_false(b_false.lt(a_true))
    assert_false(a_false.lt(a_false))


def test_src_key_equality_and_src_parts() raises:
    var k = MathSrcKey("x^2", True)
    assert_true(k == MathSrcKey("x^2", True))
    assert_false(k == MathSrcKey("x^2", False))
    var parts = k.src_parts()
    assert_equal(parts[0], "x^2")
    assert_true(parts[1])


def test_math_key_views_and_ratex() raises:
    var inline = MathKey("a+b", False, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))
    var display = MathKey("a+b", True, UInt32(0x4148_0000), 1, 2, 3, 4, UInt32(0x3F80_0000))
    assert_equal(inline.ratex_tex(), "\\textstyle a+b")
    assert_equal(display.ratex_tex(), "a+b")
    assert_true(inline.src_key() == MathSrcKey("a+b", False))
    var kp = inline.key_parts()
    assert_equal(kp[0], "a+b")
    assert_false(kp[1])
    assert_equal(kp[3], 1)
    assert_equal(kp[7], UInt32(0x3F80_0000))


def test_borrowed_key_owns_on_conversion() raises:
    var owned = MathKey("z", True, UInt32(0x4000_0000), 9, 8, 7, 6, UInt32(0x3C23_D70A))
    var b = BorrowedMathKey("z", True, UInt32(0x4000_0000), 9, 8, 7, 6, UInt32(0x3C23_D70A))
    assert_true(math_key_eq(owned, b))
    assert_true(owned == b.to_owned_key())
    var other = BorrowedMathKey("z", False, UInt32(0x4000_0000), 9, 8, 7, 6, UInt32(0x3C23_D70A))
    assert_false(math_key_eq(owned, other))
    var changed_ink = BorrowedMathKey("z", True, UInt32(0x4000_0000), 9, 8, 7, 5, UInt32(0x3C23_D70A))
    assert_false(math_key_eq(owned, changed_ink))


def test_waiting_bytes_sums_source_lengths() raises:
    var w = List[Tuple[MathSrcKey, UInt64]]()
    assert_equal(waiting_bytes(w), 0)
    w.append((MathSrcKey("abc", False), UInt64(1)))
    w.append((MathSrcKey("de", True), UInt64(2)))
    assert_equal(waiting_bytes(w), 5)


def test_merge_into_empty_takes_incoming() raises:
    var dst = List[Tuple[MathSrcKey, UInt64]]()
    var incoming = List[Tuple[MathSrcKey, UInt64]]()
    incoming.append((MathSrcKey("p", False), UInt64(4)))
    incoming.append((MathSrcKey("q", True), UInt64(2)))
    var r = merge_waiting(dst, 0, Optional[UInt64](), Optional[UInt64](), incoming^, UInt64(7))
    assert_equal(r[0], 2)
    assert_equal(r[1].value(), UInt64(7))
    assert_false(Bool(r[2]))
    assert_equal(len(dst), 2)
    assert_true(dst[0][0] == MathSrcKey("p", False))
    assert_equal(dst[1][1], UInt64(2))


def test_merge_keeps_earliest_seen_per_key() raises:
    var dst = List[Tuple[MathSrcKey, UInt64]]()
    dst.append((MathSrcKey("a", False), UInt64(5)))
    var incoming = List[Tuple[MathSrcKey, UInt64]]()
    incoming.append((MathSrcKey("a", False), UInt64(3)))
    var r = merge_waiting(dst, 1, Optional[UInt64](UInt64(4)), Optional[UInt64](), incoming^, UInt64(9))
    assert_equal(r[0], 1)
    assert_equal(r[1].value(), UInt64(4))
    assert_equal(len(dst), 1)
    assert_equal(dst[0][1], UInt64(3))


def test_merge_overflow_on_source_bytes_sets_overflow_gen() raises:
    var big = String("")
    for _ in range(70 * 1024):
        big += "y"
    var incoming = List[Tuple[MathSrcKey, UInt64]]()
    incoming.append((MathSrcKey(big, False), UInt64(1)))
    var dst = List[Tuple[MathSrcKey, UInt64]]()
    var r = merge_waiting(dst, 0, Optional[UInt64](), Optional[UInt64](), incoming^, UInt64(6))
    assert_equal(len(dst), 0)
    assert_equal(r[0], 0)
    assert_equal(r[1].value(), UInt64(6))
    assert_equal(r[2].value(), UInt64(6))


def test_merge_with_overflow_already_set_keeps_earliest() raises:
    var dst = List[Tuple[MathSrcKey, UInt64]]()
    dst.append((MathSrcKey("m", False), UInt64(1)))
    var incoming = List[Tuple[MathSrcKey, UInt64]]()
    incoming.append((MathSrcKey("n", False), UInt64(1)))
    var r = merge_waiting(dst, 1, Optional[UInt64](UInt64(2)), Optional[UInt64](UInt64(8)), incoming^, UInt64(5))
    assert_equal(len(dst), 1)
    assert_equal(r[2].value(), UInt64(5))
    assert_equal(r[1].value(), UInt64(2))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
