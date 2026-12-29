# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/span_cache.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.shape_buffer import GlyphInfo, GlyphPosition
from rune_text.engine.shaper.span_cache import DirtySpanCache, SPAN_CACHE_CAP, ShapedSpan


def _one(id: UInt32, adv: Int32) -> Tuple[List[GlyphInfo], List[GlyphPosition]]:
    var a = List[GlyphInfo]()
    a.append(GlyphInfo(id, 0))
    var b = List[GlyphPosition]()
    b.append(GlyphPosition(adv, 0, 0, 0))
    return (a^, b^)


def test_lru_eviction_isolation() raises:
    var cache = DirtySpanCache()
    assert_equal(cache.retained_bytes(), 0)
    var fs14 = UInt32(0x41600000)
    var fs16 = UInt32(0x41800000)
    for i in range(SPAN_CACHE_CAP):
        var key = List[UInt8]()
        key.append(UInt8(97 + i // 26))
        key.append(UInt8(97 + i % 26))
        key.append(58)
        key.append(83)
        var p = _one(UInt32(100 + i), Int32(500 + i))
        cache.insert(1, fs14, key, p[0], p[1])
    assert_equal(len(cache.entries), SPAN_CACHE_CAP)
    assert_false(Bool(cache.get(2, fs14, "aa:S".as_bytes())))
    assert_false(Bool(cache.get(1, fs16, "aa:S".as_bytes())))
    assert_false(Bool(cache.get(1, fs14, "aa:T".as_bytes())))
    var hit0 = cache.get(1, fs14, "aa:S".as_bytes()).value().copy()
    assert_equal(ShapedSpan(hit0^).glyphs[0].glyph_id, 100)
    var q = _one(999, 777)
    cache.insert(1, fs14, "zz:S".as_bytes(), q[0], q[1])
    assert_equal(len(cache.entries), SPAN_CACHE_CAP)
    assert_true(Bool(cache.get(1, fs14, "aa:S".as_bytes())))
    assert_false(Bool(cache.get(1, fs14, "ab:S".as_bytes())))
    assert_equal(ShapedSpan(cache.get(1, fs14, "zz:S".as_bytes()).value().copy()).positions[0].x_advance, 777)
    var long = List[UInt8]()
    for _ in range(17):
        long.append(120)
    cache.insert(1, fs14, long, q[0], q[1])
    assert_false(Bool(cache.get(1, fs14, long)))
    cache.clear_zeroize()
    assert_equal(len(cache.entries), 0)
    cache.clear_and_shrink()
    assert_equal(cache.retained_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
