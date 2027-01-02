# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/text_spec/text_str.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from std.memory import ArcPointer

from rune_el.el.text_spec.text_str import TextStr, INLINE_CAP


comptime ALPHA = "abcdefghijklmnopqrstuvwxyz012345"


def sub(a: Int, b: Int) -> String:
    var out = String("")
    var bytes = String(ALPHA).as_bytes()
    for i in range(a, b):
        out += chr(Int(bytes[i]))
    return out


def test_inline_text_str_zero_padding_and_eq() raises:
    assert_true(TextStr.from_str("") == TextStr.EMPTY())
    assert_true(TextStr.from_str("").is_static())
    for n in range(1, 33):
        var slice = sub(0, n)
        var from_ref = TextStr.from_str(slice)
        var from_parts = List[String]()
        from_parts.append(sub(0, n // 2))
        from_parts.append(sub(n // 2, n))
        var split = TextStr.from_parts(from_parts)
        var cloned = from_ref.copy()
        assert_equal(from_ref.is_inline(), n <= INLINE_CAP)
        assert_equal(split.is_inline(), n <= INLINE_CAP)
        assert_true(from_ref == TextStr.from_static(slice))
        assert_true(from_ref == TextStr.owned_from_str(slice))
        assert_true(from_ref == TextStr.from_shared(ArcPointer[String](slice)))
        assert_true(from_ref == split)
        assert_true(from_ref == cloned)
        var shorter = TextStr.from_str(sub(0, n - 1))
        assert_true(from_ref != shorter)
        for pos in [0, n // 2, n - 1]:
            var changed = sub(0, pos) + String("Z") + sub(pos + 1, n)
            assert_true(from_ref != TextStr.from_str(changed))
    for ch in ["a", "é", "中", "🦀"]:
        assert_true(TextStr.from_char(String(ch)).is_inline())


def test_wipe_and_capacity() raises:
    var t = TextStr.from_str("secret")
    t.wipe()
    assert_true(t.is_empty())
    assert_true(t.is_static())
    var shared = ArcPointer[String](String("a-shared-string-longer-than-inline"))
    var a = TextStr.from_shared(shared)
    var b = a.copy()
    assert_equal(a.capacity(), 0)
    assert_equal(b.capacity(), 0)
    assert_equal(shared.count(), 3)
    assert_equal(a.len(), b.len())
    var o = TextStr.from_str("a-string-longer-than-twenty-two")
    assert_equal(o.capacity(), o.len())
    o.materialize_owned()
    assert_equal(o.capacity(), o.len())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
