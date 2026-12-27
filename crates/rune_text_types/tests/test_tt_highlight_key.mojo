# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/highlight_key_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Set
from std.hash import hash
from std.memory import ArcPointer, Pointer
from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_highlight_key import HighlightKey, INLINE_CAP


def test_inline_and_shared_boundary_including_utf8() raises:
    var empty = HighlightKey()
    assert_true(empty.is_inline())
    assert_true(empty.is_empty())
    assert_equal(empty.heap_bytes(), 0)
    assert_equal(String(empty.as_str()), "")
    assert_equal(INLINE_CAP, 22 if size_of[Int]() == 8 else 10)

    for width in range(INLINE_CAP + 5):
        var raw = String("a") * width
        var key = HighlightKey.new(raw)
        assert_equal(String(key.as_str()), raw)
        assert_equal(len(key), width)
        assert_equal(key.is_inline(), width <= INLINE_CAP)
        assert_equal(key.heap_bytes(), 0 if width <= INLINE_CAP else width)
        if key.is_inline():
            var key_address = Int(Pointer(to=key))
            var data_address = Int(key.as_str().as_bytes().unsafe_ptr())
            assert_true(key_address <= data_address < key_address + size_of[HighlightKey]())

    var utf8_at = String("é") * (INLINE_CAP // 2)
    var key_at = HighlightKey.new(utf8_at)
    assert_true(key_at.is_inline())
    assert_equal(String(key_at.as_str()), utf8_at)
    assert_equal(key_at.heap_bytes(), 0)

    var utf8_over = utf8_at + "é"
    var key_over = HighlightKey.new(utf8_over)
    assert_false(key_over.is_inline())
    assert_equal(String(key_over.as_str()), utf8_over)
    assert_equal(key_over.heap_bytes(), utf8_over.byte_length())


def test_conversions_and_shared_pointer_reuse() raises:
    var short = String("hit-1")
    var short_arc = ArcPointer(short.copy())
    var from_short_arc = HighlightKey.from_shared(short_arc)
    assert_true(from_short_arc.is_inline())
    assert_equal(from_short_arc.heap_bytes(), 0)
    assert_equal(String(from_short_arc.as_str()), short)

    var long = String("x") * (INLINE_CAP + 8)
    var long_arc = ArcPointer(long.copy())
    var long_address = Int(long_arc[].as_bytes().unsafe_ptr())
    var from_long_arc = HighlightKey.from_shared(long_arc)
    var cloned = from_long_arc.copy()
    assert_equal(Int(from_long_arc.as_str().as_bytes().unsafe_ptr()), long_address)
    assert_equal(Int(cloned.as_str().as_bytes().unsafe_ptr()), long_address)
    assert_false(cloned.is_inline())
    assert_equal(cloned.heap_bytes(), long.byte_length())
    assert_equal(String(cloned.as_str()), long)


def test_ordering_hashing_and_formatting() raises:
    var a = HighlightKey.new("alpha")
    var b = HighlightKey.new("beta")
    var long = String("z") * (INLINE_CAP + 5)
    var c = HighlightKey.new(long)
    assert_true(a < b and b < c)
    assert_equal(hash(a), hash(a.as_str()))
    assert_equal(hash(c), hash(c.as_str()))
    assert_equal(hash(a), hash(String("alpha")))
    assert_equal(hash(c), hash(long))
    assert_equal(String(a), "alpha")
    var set = Set[HighlightKey]()
    set.add(a.copy())
    set.add(c.copy())
    assert_true(HighlightKey.new("alpha") in set)
    assert_true(HighlightKey.new(long) in set)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
