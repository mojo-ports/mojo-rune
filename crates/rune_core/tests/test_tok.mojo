# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tok/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The pointer-identity, thread-contention and allocator-panic tests do not apply to an owned-String pool.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.tok import *
from rune_core.color import oklch, Color


def close(a: Color, b: Color) -> Bool:
    # compile-time folding vs runtime evaluation may differ by an ulp (fp contraction)
    return abs(a.r - b.r) < 1e-6 and abs(a.g - b.g) < 1e-6 and abs(a.b - b.b) < 1e-6 and a.a == b.a


def test_pool_deduplicates() raises:
    var pool = InternPool(8, 128)
    var a = pool.try_intern("Iosevka")
    var b = pool.try_intern("Iosevka")
    assert_true(a.ok and b.ok)
    assert_equal(a.value, "Iosevka")
    assert_equal(pool.len(), 1)
    assert_equal(pool.utf8_bytes(), 7)


def test_empty_string_and_whitespace_family_skip_pool() raises:
    var pool = InternPool(0, 0)
    var e = pool.try_intern("")
    assert_true(e.ok and e.value == "")
    assert_equal(pool.len(), 0)
    assert_equal(pool.interned_bytes(), 0)
    assert_true(Family.try_intern(pool, "").value().is_sans())
    assert_true(Family.try_intern(pool, "   \t\r\n  ").value().is_sans())
    assert_true(Family.intern(pool, "").is_sans())
    assert_true(Family.intern(pool, "  ").is_sans())
    var style = TextStyle(14.0, 500.0)
    assert_true(style.try_intern_features(pool, "").value() == style.with_features(""))
    assert_true(style.try_intern_variations(pool, "").value() == style.with_variations(""))


def test_pool_enforces_entry_cap_while_preserving_hits() raises:
    var pool = InternPool(3, 1024)
    var names: List[String] = ["f0", "f1", "f2"]
    for i in range(3):
        assert_true(pool.try_intern(names[i]).ok)
    assert_equal(pool.len(), 3)
    var over = pool.try_intern("f3")
    assert_true(not over.ok and over.cap == InternCap.Entries)
    for i in range(3):
        assert_true(pool.try_intern(names[i]).ok)
    assert_true(pool.try_intern("").ok)
    assert_equal(pool.len(), 3)


def test_pool_enforces_byte_cap_while_preserving_hits() raises:
    var pool = InternPool(16, 8)
    assert_true(pool.try_intern("abcd").ok)
    assert_true(pool.try_intern("efgh").ok)
    assert_equal(pool.utf8_bytes(), 8)
    var x = pool.try_intern("x")
    assert_true(not x.ok and x.cap == InternCap.Bytes)
    var big = pool.try_intern("0123456789")
    assert_true(not big.ok and big.cap == InternCap.Bytes)
    assert_true(pool.try_intern("abcd").ok)
    assert_true(pool.try_intern("efgh").ok)


def test_retained_bytes_and_caps() raises:
    var pool = InternPool(8, 256)
    assert_equal(pool.interned_bytes(), 0)
    assert_equal(MAX_INTERNED_STRINGS, 512)
    assert_equal(MAX_INTERNED_BYTES, 32 * 1024)
    _ = pool.try_intern("Inter")
    _ = pool.try_intern("'tnum' 1")
    assert_equal(pool.utf8_bytes(), 5 + 8)
    assert_true(pool.interned_bytes() > pool.utf8_bytes())


def test_family_and_text_style_intern_apis() raises:
    var pool = InternPool()
    var f1 = Family.intern(pool, "Inter Display")
    var f2o = Family.try_intern(pool, "Inter Display")
    var f2 = f2o.take()
    assert_true(f1 == f2)
    match f1:
        case Family.Named(n):
            assert_equal(n, "Inter Display")
        case _:
            assert_true(False)
    var base = TextStyle(15.0, 600.0).with_features("'liga' 0").with_variations("'wght' 600")
    var s1 = base.intern_features(pool, "'ss01' 1, 'tnum' 1")
    var s2o = base.try_intern_features(pool, "'ss01' 1, 'tnum' 1")
    var s2 = s2o.take()
    assert_equal(s1.features, "'ss01' 1, 'tnum' 1")
    assert_equal(s1.features, s2.features)
    assert_equal(s1.size, 15.0)
    assert_equal(s1.weight, 600.0)
    var v1 = base.intern_variations(pool, "'opsz' 15, 'wght' 600")
    assert_equal(v1.variations, "'opsz' 15, 'wght' 600")
    assert_true(pool.interned_bytes() > 0)
    var oversized = String("")
    for _ in range(MAX_INTERNED_BYTES + 1):
        oversized += "x"
    assert_true(not Family.try_intern(pool, oversized))
    assert_true(Family.intern(pool, oversized).is_sans())
    assert_true(not base.try_intern_features(pool, oversized))
    assert_true(base.intern_features(pool, oversized) == base.with_features(""))
    assert_true(not base.try_intern_variations(pool, oversized))
    assert_true(base.intern_variations(pool, oversized) == base.with_variations(""))


def test_text_style_builders_and_theme() raises:
    var s = TextStyle(13.0, 400.0)
    assert_equal(s.line_px(), 16.25)
    assert_equal(s.lh(20.0).line_px(), 20.0)
    assert_true(s.mono().family.is_mono())
    assert_true(s.with_italic().italic)
    var o = s.with_optical_size(17.0)
    assert_true(o.optical_size == OpticalSize.Fixed(17.0))
    assert_true(o.optical_size != OpticalSize.Auto())
    assert_equal(type_BODY().size, 13.0)
    assert_equal(type_SECTION().size, 11.5)
    assert_true(close(theme(True).bg, oklch(0.185, 0.004, 265.0)))
    assert_true(close(theme(False).card, oklch(1.0, 0.0, 0.0)))
    assert_equal(len(ACCENT_NAMES()), 6)
    assert_true(close(accent(6, False), accent(0, False)))
    assert_equal(LEAD().duration, 0.2)
    assert_equal(SPACE_S6, 24.0)
    assert_equal(RADIUS_LG, 12.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
