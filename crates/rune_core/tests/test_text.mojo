# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/text_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.sys import size_of
from rune_core.text import Affinity, default_affinity, encode_wide_nul, encode_wide_nul_into


def utf16_to_string(w: List[UInt16], n: Int) -> String:
    """Decodes the first `n` UTF-16 units (surrogate pairs included) back to a String."""
    var out = String()
    var i = 0
    while i < n:
        var u = UInt32(w[i])
        if u >= 0xD800 and u < 0xDC00 and i + 1 < n:
            var lo = UInt32(w[i + 1])
            u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
            i += 1
        out += String(Codepoint(unsafe_unchecked_codepoint=u))
        i += 1
    return out


def test_affinity_default_layout_and_invert() raises:
    assert_true(default_affinity() == Affinity.Downstream)
    # layout rule: size_of::<Affinity>() == 1 and the repr(u8) discriminants
    assert_equal(size_of[Affinity](), 1)
    assert_equal(Int(Affinity.Downstream.value()), 0)
    assert_equal(Int(Affinity.Upstream.value()), 1)
    assert_true(Affinity.Downstream.invert() == Affinity.Upstream)
    assert_true(Affinity.Upstream.invert() == Affinity.Downstream)
    # HashSet semantics: two distinct keys, a repeated insert adds nothing
    var seen = Dict[Int, Bool]()
    seen[Int(Affinity.Downstream.value())] = True
    seen[Int(Affinity.Upstream.value())] = True
    seen[Int(Affinity.Downstream.value())] = True
    assert_equal(len(seen), 2)


def test_encode_wide_nul_matches_utf16_with_terminator() raises:
    var empty = encode_wide_nul(String(""))
    assert_equal(len(empty), 1)
    assert_equal(Int(empty[0]), 0)

    var sample = String("rune-task: café 🚀")
    var wide = encode_wide_nul(sample)
    assert_equal(Int(wide[len(wide) - 1]), 0)
    assert_equal(utf16_to_string(wide, len(wide) - 1), sample)

    var reused = List[UInt16]()
    var parts = List[String]()
    parts.append(String("rune-task: "))
    parts.append(String("idle"))
    encode_wide_nul_into(reused, parts)
    assert_equal(Int(reused[len(reused) - 1]), 0)
    assert_equal(utf16_to_string(reused, len(reused) - 1), "rune-task: idle")
    var cap_after_first = reused.capacity()
    var ok = List[String]()
    ok.append(String("ok"))
    encode_wide_nul_into(reused, ok)
    assert_equal(len(reused), 3)
    assert_equal(Int(reused[0]), Int(UInt8(ord("o"))))
    assert_equal(Int(reused[1]), Int(UInt8(ord("k"))))
    assert_equal(Int(reused[2]), 0)
    # layout rule: capacity is reused, not released
    assert_true(reused.capacity() == cap_after_first)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
