# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/width_cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_types.tt_css import FontFamilyName
from rune_text_fonts.fonts_lazy_pua import FamilyRange
from rune_text_fonts.fonts_web_fallback import (
    PLATFORM_FAMILY_NAME,
    EmojiScopeStack,
    RoutedEmoji,
    build_platform_family_scope,
    format_canvas_font,
)
from rune_text_types.tt_span import Span
from rune_text_fonts.fonts_width_cache import (
    BLANK,
    MAX_SINGLE_CACHED_PREFIXES,
    MAX_WIDTH_CACHE_ENTRIES,
    MAX_WIDTH_CACHE_PREFIXES,
    SCRATCH_CAP,
    CachedWidths,
    DirectStore,
    FontKey,
    PlatformGlyph,
    PlatformText,
    ShapeMeasure,
    RunUnits,
    ShapeScratch,
    WidthSource,
    WidthCache,
    collect_cacheable_prefixes,
    font_digest,
    isolates_graphemes,
    joins,
    sanitize_prefix,
    shape_with,
    shape_with_families,
    write_canvas_font,
)


def chrs(*cps: Int) -> String:
    var s = String("")
    for c in cps:
        s += chr(c)
    return s^


def f32s(*xs: Float32) -> List[Float32]:
    var l = List[Float32]()
    for x in xs:
        l.append(x)
    return l^


def cw(widths: List[Float32]) -> CachedWidths:
    return CachedWidths.from_slice(widths).value().copy()


def bget(cache: WidthCache, font: String, rtl: Bool, lang: String, text: String) -> Optional[CachedWidths]:
    return cache.bucket_get(cache.font_index(font, rtl, lang), text)


def chars(s: String) -> Int:
    var n = 0
    for _ in s.codepoints():
        n += 1
    return n


def utf16_slice(text: String, start: Int, length: Int) -> String:
    var units = List[UInt16]()
    for c in text.codepoints():
        var v = Int(c)
        if v >= 0x10000:
            v -= 0x10000
            units.append(UInt16(0xD800 + (v >> 10)))
            units.append(UInt16(0xDC00 + (v & 0x3FF)))
        else:
            units.append(UInt16(v))
    var out = String("")
    var i = start
    while i < start + length:
        var u = Int(units[i])
        if u >= 0xD800 and u < 0xDC00:
            var lo = Int(units[i + 1])
            out += chr(0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00))
            i += 2
        else:
            out += chr(u)
            i += 1
    return out^


struct Built(Copyable):
    var text: String
    var units: List[UInt32]
    var graphemes: List[UInt32]
    var labels: List[String]

    def __init__(out self):
        self.text = String("")
        self.units = List[UInt32]()
        self.graphemes = List[UInt32]()
        self.labels = List[String]()


def build_run_offsets(unit_clusters: List[List[String]]) -> Built:
    var b = Built()
    for clusters in unit_clusters:
        b.units.append(UInt32(len(b.text.as_bytes())))
        for cluster in clusters:
            b.graphemes.append(UInt32(len(b.text.as_bytes())))
            b.text += cluster
            b.labels.append(cluster)
    return b^


def sl(*xs: String) -> List[String]:
    var l = List[String]()
    for x in xs:
        l.append(x)
    return l^


def ul(*xs: List[String]) -> List[List[String]]:
    var l = List[List[String]]()
    for x in xs:
        l.append(x.copy())
    return l^


# Width functions of the upstream closures, selected by `kind`.
comptime K_CJK_CHWS = 0
comptime K_NARROW900 = 1
comptime K_NARROW800 = 2
comptime K_LATIN = 3
comptime K_ARABIC = 4
comptime K_DEVA = 5
comptime K_CLUSTER = 6
comptime K_QUOTES = 7
comptime K_CONST8 = 8
comptime K_LEN7 = 9
comptime K_DUP = 10
comptime K_FAIL = 11
comptime K_CONST16 = 12
comptime K_FAMILY = 13


struct TestMeasure(ShapeMeasure, Copyable):
    var kind: Int
    var calls: Int
    var recorded: List[String]
    var counts: List[Int]
    var fonts: List[String]
    var texts: List[String]
    var unexpected: List[String]

    def __init__(out self, kind: Int):
        self.kind = kind
        self.calls = 0
        self.recorded = List[String]()
        self.counts = List[Int]()
        self.fonts = List[String]()
        self.texts = List[String]()
        self.unexpected = List[String]()

    def width_of(mut self, seg: String, font: String) -> Float64:
        var k = self.kind
        if k == K_CJK_CHWS:
            if seg == "（主" or seg == "（輔" or seg == "（含" or seg == "（論" or seg == "點）" or seg == "據）" or seg == "（）" or seg == "）：":
                return 24.0
            if seg == "（）：":
                return 32.0
            if seg == "點）：" or seg == "據）：":
                return 40.0
            if seg == " ":
                return 4.0
            return Float64(chars(seg)) * 16.0
        if k == K_NARROW900:
            return 900.0 if chars(seg) > 1 else 16.0
        if k == K_NARROW800:
            return 800.0 if chars(seg) > 1 else 16.0
        if k == K_LATIN:
            if seg == "A":
                return 10.0
            if seg == "AV":
                return 18.5
            if seg == "T":
                return 9.0
            if seg == "To":
                return 16.5
            if seg == "f":
                return 5.0
            if seg == "fi":
                return 9.0
            if seg == " ":
                return 4.0
        elif k == K_ARABIC:
            if seg == chrs(0x633):
                return 8.0
            if seg == chrs(0x633, 0x644):
                return 14.0
            if seg == chrs(0x633, 0x644, 0x627):
                return 18.0
            if seg == chrs(0x633, 0x644, 0x627, 0x645):
                return 25.0
        elif k == K_DEVA:
            if seg == chrs(0x928):
                return 9.0
            if seg == chrs(0x928, 0x92E):
                return 18.0
            if seg == chrs(0x928, 0x92E, 0x938, 0x94D, 0x924, 0x947):
                return 31.0
        elif k == K_CLUSTER:
            if seg == chrs(0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467, 0x200D, 0x1F466):
                return 20.0
            if seg == chrs(0x2764, 0xFE0F):
                return 18.0
            if (
                seg == chrs(0x304B, 0x3099)
                or seg == "（"
                or seg == "）"
                or seg == "："
                or seg == "“"
                or seg == "主"
                or seg == "”"
            ):
                return 16.0
            return 24.0
        elif k == K_QUOTES:
            if seg == "“":
                return 6.0
            if seg == "“A":
                return 14.5
            if seg == "“A”":
                return 19.5
        elif k == K_CONST8:
            return 8.0
        elif k == K_LEN7:
            return Float64(len(seg.as_bytes())) * 7.0
        elif k == K_DUP:
            if seg == "A":
                return 10.0
            if seg == "AV":
                return 8.0
            if seg == " ":
                return 4.0
            if seg == " T":
                return 12.0
            if seg == " To":
                return 19.0
        elif k == K_FAIL:
            self.unexpected.append(seg)
            return 0.0
        elif k == K_CONST16:
            return 16.0
        elif k == K_FAMILY:
            if '"SpanColor"' in font:
                return 24.0
            if '"OpenMono"' in font:
                return 18.0
            return 14.0
        self.unexpected.append(seg)
        return 0.0

    def measure(mut self, font: String, text: String, spans: List[UInt32], ends: List[UInt32]) -> List[Float64]:
        self.calls += 1
        self.fonts.append(font)
        self.texts.append(text)
        var widths = List[Float64]()
        var idx = 0
        var i = 0
        while i + 2 < len(spans):
            var start = Int(spans[i])
            var count = Int(spans[i + 2])
            for _ in range(count):
                var seg = utf16_slice(text, start, Int(ends[idx]))
                widths.append(self.width_of(seg, font))
                self.recorded.append(seg)
                self.counts.append(count)
                idx += 1
            i += 3
        if idx != len(ends):
            self.unexpected.append("idx != ends")
        return widths^


struct RunOut(Copyable):
    var glyphs: List[PlatformGlyph]
    var recorded: List[String]
    var counts: List[Int]
    var calls: Int
    var unexpected: List[String]

    def __init__(out self):
        self.glyphs = List[PlatformGlyph]()
        self.recorded = List[String]()
        self.counts = List[Int]()
        self.calls = 0
        self.unexpected = List[String]()


def shape_run(
    text: String,
    unit_starts: List[UInt32],
    graphemes: List[UInt32],
    rtl: Bool,
    lang: String,
    mut store: DirectStore,
    mut scratch: ShapeScratch,
    kind: Int,
) -> RunOut:
    var run = PlatformText(text, 16.0, 400.0, False, rtl, Optional[String](lang), unit_starts, graphemes)
    var m = TestMeasure(kind)
    var out = List[PlatformGlyph]()
    shape_with(run, "sans-serif", 0, scratch, store, m, out)
    scratch.clear_and_trim()
    var r = RunOut()
    r.glyphs = out^
    r.recorded = m.recorded.copy()
    r.counts = m.counts.copy()
    r.calls = m.calls
    r.unexpected = m.unexpected.copy()
    return r^


def shape_run_built(b: Built, rtl: Bool, lang: String, mut store: DirectStore, mut scratch: ShapeScratch, kind: Int) -> RunOut:
    return shape_run(b.text, b.units, b.graphemes, rtl, lang, store, scratch, kind)


def all_counts(counts: List[Int], n: Int) -> Bool:
    for c in counts:
        if c != n:
            return False
    return True


def advances(g: List[PlatformGlyph]) -> List[Float32]:
    var l = List[Float32]()
    for x in g:
        l.append(x.advance)
    return l^


def fkey16(lang: String) -> String:
    return format_canvas_font(16.0, 400, False, "sans-serif")


def test_hit_miss_single_and_multi_and_generation_reset() raises:
    var cache = WidthCache()
    var font = String("400 14px sans-serif")
    assert_equal(cache.font_index(font, False, "en"), -1)
    cache.insert(font, False, "en", " ", CachedWidths.Single(4.0))
    cache.insert(font, False, "en", chr(0x1F525), cw(f32s(14.0)))
    cache.insert(font, False, "en", "hello", cw(f32s(6.0, 12.0, 15.0, 18.0, 24.0)))
    assert_equal(cache.entries, 3)
    assert_equal(cache.total_prefixes, 7)
    var idx = cache.font_index(font, False, "en")
    assert_true(idx >= 0)
    assert_true(cache.bucket_get(idx, " ").value() == CachedWidths.Single(4.0))
    assert_true(cache.bucket_get(idx, chr(0x1F525)).value() == CachedWidths.Single(14.0))
    assert_true(cache.bucket_get(idx, "hello").value().as_list() == f32s(6.0, 12.0, 15.0, 18.0, 24.0))
    assert_equal(cache.font_index(font, True, "ar"), -1)
    cache.sync_generation(0)
    assert_equal(cache.entries, 3)
    cache.sync_generation(1)
    assert_equal(cache.entries, 0)
    assert_equal(cache.total_prefixes, 0)
    assert_equal(cache.font_index(font, False, "en"), -1)


def test_replacement_updates_total_prefixes_and_oversized_is_skipped() raises:
    var cache = WidthCache()
    var f = String("400 14px sans-serif")
    cache.insert(f, False, "", "ab", cw(f32s(5.0, 10.0)))
    assert_equal((cache.entries, cache.total_prefixes), (1, 2))
    cache.insert(f, False, "", "ab", cw(f32s(3.0, 6.0, 9.0, 12.0)))
    assert_equal((cache.entries, cache.total_prefixes), (1, 4))
    cache.insert(f, False, "", "ab", CachedWidths.Single(7.0))
    assert_equal((cache.entries, cache.total_prefixes), (1, 1))
    var huge = List[Float32]()
    for _ in range(MAX_SINGLE_CACHED_PREFIXES + 1):
        huge.append(1.0)
    cache.insert(f, False, "", "huge", cw(huge))
    assert_equal((cache.entries, cache.total_prefixes), (1, 1))
    assert_false(Bool(bget(cache, f, False, "", "huge")))


def test_entry_and_prefix_caps_evict_cleanly() raises:
    var cache = WidthCache()
    var f = String("400 14px sans-serif")
    for i in range(MAX_WIDTH_CACHE_ENTRIES):
        cache.insert(f, False, "", "u" + String(i), CachedWidths.Single(Float32(i)))
    assert_equal((cache.entries, cache.total_prefixes), (MAX_WIDTH_CACHE_ENTRIES, MAX_WIDTH_CACHE_ENTRIES))
    cache.insert(f, False, "", "overflow", CachedWidths.Single(99.0))
    assert_equal((cache.entries, cache.total_prefixes), (1, 1))
    assert_true(bget(cache, f, False, "", "overflow").value() == CachedWidths.Single(99.0))

    var pcache = WidthCache()
    var chunk = List[Float32]()
    for _ in range(MAX_SINGLE_CACHED_PREFIXES):
        chunk.append(1.0)
    var fit = MAX_WIDTH_CACHE_PREFIXES // MAX_SINGLE_CACHED_PREFIXES
    for i in range(fit):
        pcache.insert(f, False, "", "w" + String(i), cw(chunk))
    assert_equal((pcache.entries, pcache.total_prefixes), (fit, MAX_WIDTH_CACHE_PREFIXES))
    pcache.insert(f, False, "", "next", CachedWidths.Single(2.0))
    assert_equal((pcache.entries, pcache.total_prefixes), (1, 1))


def test_sanitize_and_collect_preserve_decreasing_prefixes_and_skip_non_finite() raises:
    var buf = List[Float32]()
    var raw: List[Float64] = [10.0, 8.0]
    assert_true(collect_cacheable_prefixes(raw, 0, 2, buf))
    assert_true(buf == f32s(10.0, 8.0))
    var before = Float32(0.0)
    var adv = List[Float32]()
    for w in buf:
        adv.append(w - before)
        before = w
    assert_true(adv == f32s(10.0, -2.0))
    assert_equal(adv[0] + adv[1], 8.0)

    var inf = Float64(1e300) * Float64(1e300)
    var nan = inf - inf
    var a: List[Float64] = [10.0, nan]
    var b: List[Float64] = [10.0, inf]
    var c: List[Float64] = [10.0, 1.7976931348623157e308]
    var d: List[Float64] = [10.0]
    assert_false(collect_cacheable_prefixes(a, 0, 2, buf))
    assert_false(collect_cacheable_prefixes(b, 0, 2, buf))
    assert_false(collect_cacheable_prefixes(c, 0, 2, buf))
    assert_false(collect_cacheable_prefixes(d, 0, 2, buf))
    assert_equal(sanitize_prefix(8.0, 10.0), 8.0)
    assert_equal(sanitize_prefix(nan, 10.0), 10.0)
    assert_equal(sanitize_prefix(inf, 10.0), 10.0)
    assert_equal(sanitize_prefix(1.7976931348623157e308, 10.0), 10.0)


def test_cjk_fullwidth_punctuation_uses_isolated_widths_and_deduplicates() raises:
    var iso: List[Int] = [0xFE10, 0xFE50, 0x16FE0, 0x1B000, 0xFF08, 0xFF09, 0xFF1A, 0x4E3B]
    for ch in iso:
        assert_true(isolates_graphemes(UInt32(ch)))
    var non: List[Int] = [0x41, 0x7A, 0x20, 0x201C, 0x201D]
    for ch in non:
        assert_false(isolates_graphemes(UInt32(ch)))

    var cases = List[List[List[String]]]()
    cases.append(ul(sl("（", "主"), sl("論"), sl("點", "）", "：")))
    cases.append(ul(sl("（", "輔"), sl("助"), sl("論"), sl("據", "）", "："), sl("選")))
    cases.append(ul(sl("區"), sl("塊", " "), sl("（", "含"), sl("選"), sl("取")))
    cases.append(ul(sl("（", "）", "：")))
    var fk = format_canvas_font(16.0, 400, False, "sans-serif")

    for cs in cases:
        var b = build_run_offsets(cs)
        var store = DirectStore()
        var scratch = ShapeScratch()
        var r = shape_run_built(b, False, "zh-Hant", store, scratch, K_CJK_CHWS)
        assert_equal(r.calls, 1)
        assert_true(all_counts(r.counts, 1))
        assert_equal(len(r.glyphs), len(b.labels))
        var bi = store.cache.font_index(fk, False, "zh-Hant")
        assert_true(bi >= 0)
        assert_false(Bool(store.cache.bucket_get(bi, "（主")))
        assert_false(Bool(store.cache.bucket_get(bi, "點）：")))
        for i in range(len(r.glyphs)):
            var g = r.glyphs[i].copy()
            var label = b.labels[i]
            assert_equal(g.x_offset, 0.0)
            if label == " ":
                assert_equal(g.id, BLANK)
                assert_equal(g.advance, 4.0)
                assert_true(store.cache.bucket_get(bi, " ").value() == CachedWidths.Single(4.0))
            else:
                assert_true(g.id != BLANK)
                assert_equal(store.units.text_of(g.id).value(), label)
                assert_equal(g.advance, 16.0)
                assert_true(store.cache.bucket_get(bi, label).value() == CachedWidths.Single(16.0))
        var warm = shape_run_built(b, False, "zh-Hant", store, scratch, K_CJK_CHWS)
        assert_equal(warm.calls, 0)
        assert_equal(len(warm.recorded), 0)
        assert_true(warm.glyphs == r.glyphs)

    # Within-run deduplication across `論 （論` and `（論 論`.
    for which in range(2):
        var dcase = ul(sl("論", " "), sl("（", "論")) if which == 0 else ul(sl("（", "論", " "), sl("論"))
        var expected = sl("論", " ", "（") if which == 0 else sl("（", "論", " ")
        var first_idx = 0 if which == 0 else 1
        var dup_idx = 3
        var b = build_run_offsets(dcase)
        var store = DirectStore()
        var scratch = ShapeScratch()
        var r = shape_run_built(b, False, "zh-Hant", store, scratch, K_CJK_CHWS)
        assert_true(r.recorded == expected)
        assert_true(all_counts(r.counts, 1))
        assert_equal(r.glyphs[first_idx].id, r.glyphs[dup_idx].id)
        assert_equal(r.glyphs[first_idx].advance, 16.0)
        assert_equal(r.glyphs[dup_idx].advance, 16.0)
        assert_equal(store.units.len(), 2)


def test_no_wrap_long_cjk_run_measures_isolated_without_prefix_limit_drift() raises:
    var repeated = String("")
    for _ in range(12):
        repeated += "（主論點）："
    var rep_graphemes = List[UInt32]()
    var pos = 0
    for c in repeated.codepoints():
        rep_graphemes.append(UInt32(pos))
        pos += len(String(c).as_bytes())
    assert_equal(len(rep_graphemes), 72)
    var store = DirectStore()
    var scratch = ShapeScratch()
    var r = shape_run(repeated, [UInt32(0)], rep_graphemes, False, "zh-Hant", store, scratch, K_NARROW900)
    assert_equal(r.calls, 1)
    assert_equal(len(r.recorded), 6)
    assert_true(all_counts(r.counts, 1))
    assert_equal(len(r.glyphs), 72)
    var total = Float32(0.0)
    for g in r.glyphs:
        assert_true(g.id != BLANK and g.advance == 16.0)
        total += g.advance
    assert_equal(total, Float32(72.0 * 16.0))

    var distinct = String("（")
    for i in range(68):
        distinct += chr(0x4E00 + i)
    distinct += "）"
    var dist_graphemes = List[UInt32]()
    pos = 0
    for c in distinct.codepoints():
        dist_graphemes.append(UInt32(pos))
        pos += len(String(c).as_bytes())
    assert_equal(len(dist_graphemes), 70)
    var dstore = DirectStore()
    var d = shape_run(distinct, [UInt32(0)], dist_graphemes, False, "zh-Hant", dstore, scratch, K_NARROW800)
    assert_equal(len(d.recorded), 70)
    assert_true(all_counts(d.counts, 1))
    var dtotal = Float32(0.0)
    for g in d.glyphs:
        dtotal += g.advance
    assert_equal(dtotal, Float32(70.0 * 16.0))
    assert_equal(dstore.units.len(), 70)


def test_latin_kerning_preserves_prefix_deltas_and_multi_cache() raises:
    var b = build_run_offsets(ul(sl("A", "V", " "), sl("T", "o", " "), sl("f", "i")))
    var store = DirectStore()
    var scratch = ShapeScratch()
    var r = shape_run_built(b, False, "en", store, scratch, K_LATIN)
    assert_equal(r.calls, 1)
    assert_equal(len(r.unexpected), 0)
    assert_true(advances(r.glyphs) == f32s(10.0, 8.5, 4.0, 9.0, 7.5, 4.0, 5.0, 4.0))
    for i in range(len(r.glyphs)):
        if b.labels[i] == " ":
            assert_equal(r.glyphs[i].id, BLANK)
        else:
            assert_true(r.glyphs[i].id != BLANK)
            assert_equal(store.units.text_of(r.glyphs[i].id).value(), b.labels[i])
    var fk = format_canvas_font(16.0, 400, False, "sans-serif")
    var bi = store.cache.font_index(fk, False, "en")
    assert_true(bi >= 0)
    var av = store.cache.bucket_get(bi, "AV").value().copy()
    assert_true(av.multi and av.many == f32s(10.0, 18.5))
    var to = store.cache.bucket_get(bi, "To").value().copy()
    assert_true(to.multi and to.many == f32s(9.0, 16.5))
    var fi = store.cache.bucket_get(bi, "fi").value().copy()
    assert_true(fi.multi and fi.many == f32s(5.0, 9.0))
    assert_true(store.cache.bucket_get(bi, " ").value() == CachedWidths.Single(4.0))
    var warm = shape_run_built(b, False, "en", store, scratch, K_LATIN)
    assert_equal(warm.calls, 0)
    assert_true(warm.glyphs == r.glyphs)


def test_joining_scripts_preserve_whole_unit_carrier_placement() raises:
    var store = DirectStore()
    var scratch = ShapeScratch()
    var ar = build_run_offsets(ul(sl(chrs(0x633), chrs(0x644), chrs(0x627), chrs(0x645))))
    var a = shape_run_built(ar, True, "ar", store, scratch, K_ARABIC)
    assert_equal(len(a.unexpected), 0)
    assert_true(all_counts(a.counts, 4))
    assert_true(advances(a.glyphs) == f32s(8.0, 6.0, 4.0, 7.0))
    assert_equal(a.glyphs[0].id, BLANK)
    assert_equal(a.glyphs[1].id, BLANK)
    assert_equal(a.glyphs[2].id, BLANK)
    assert_true(a.glyphs[3].id != BLANK)
    assert_equal(store.units.text_of(a.glyphs[3].id).value(), chrs(0x633, 0x644, 0x627, 0x645))

    var hi = build_run_offsets(ul(sl(chrs(0x928), chrs(0x92E), chrs(0x938, 0x94D, 0x924, 0x947))))
    var h = shape_run_built(hi, False, "hi", store, scratch, K_DEVA)
    assert_equal(len(h.unexpected), 0)
    assert_true(all_counts(h.counts, 3))
    assert_true(advances(h.glyphs) == f32s(9.0, 9.0, 13.0))
    assert_true(h.glyphs[0].id != BLANK)
    assert_equal(store.units.text_of(h.glyphs[0].id).value(), chrs(0x928, 0x92E, 0x938, 0x94D, 0x924, 0x947))
    assert_equal(h.glyphs[1].id, BLANK)
    assert_equal(h.glyphs[2].id, BLANK)


def test_multi_scalar_grapheme_clusters_measure_and_intern_whole_cluster() raises:
    var fam = chrs(0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467, 0x200D, 0x1F466)
    var heart = chrs(0x2764, 0xFE0F)
    var ka = chrs(0x304B, 0x3099)
    var cases = List[List[List[String]]]()
    var expect = List[List[Float32]]()
    cases.append(ul(sl("（", fam), sl("）", "：")))
    expect.append(f32s(16.0, 20.0, 16.0, 16.0))
    cases.append(ul(sl("（", heart), sl("）")))
    expect.append(f32s(16.0, 18.0, 16.0))
    cases.append(ul(sl("（", ka), sl("）")))
    expect.append(f32s(16.0, 16.0, 16.0))
    cases.append(ul(sl("“", "主"), sl("”", "：")))
    expect.append(f32s(16.0, 16.0, 16.0, 16.0))
    var fk = format_canvas_font(16.0, 400, False, "sans-serif")
    for k in range(len(cases)):
        var b = build_run_offsets(cases[k])
        var store = DirectStore()
        var scratch = ShapeScratch()
        var r = shape_run_built(b, False, "ja", store, scratch, K_CLUSTER)
        assert_true(all_counts(r.counts, 1))
        assert_true(advances(r.glyphs) == expect[k])
        var bi = store.cache.font_index(fk, False, "ja")
        assert_true(bi >= 0)
        for i in range(len(r.glyphs)):
            assert_true(r.glyphs[i].id != BLANK)
            assert_equal(store.units.text_of(r.glyphs[i].id).value(), b.labels[i])
            assert_true(store.cache.bucket_get(bi, b.labels[i]).value() == CachedWidths.Single(expect[k][i]))

    var en = build_run_offsets(ul(sl("“", "A", "”")))
    var store = DirectStore()
    var scratch = ShapeScratch()
    var r = shape_run_built(en, False, "en", store, scratch, K_QUOTES)
    assert_equal(len(r.unexpected), 0)
    assert_true(all_counts(r.counts, 3))
    assert_true(advances(r.glyphs) == f32s(6.0, 8.5, 5.0))


struct FamMeasure(ShapeMeasure, Copyable):
    var inner: TestMeasure

    def __init__(out self):
        self.inner = TestMeasure(K_FAMILY)

    def measure(mut self, font: String, text: String, spans: List[UInt32], ends: List[UInt32]) -> List[Float64]:
        return self.inner.measure(font, text, spans, ends)


def named(n: String) -> FontFamilyName:
    return FontFamilyName.named(n)


def test_shape_with_families_splits_merged_platform_run_across_css_boundaries() raises:
    var sans = List[FontFamilyName]()
    sans.append(named("InterVariable"))
    sans.append(named(PLATFORM_FAMILY_NAME))
    var mono = List[FontFamilyName]()
    mono.append(named("OpenMono"))
    mono.append(named(PLATFORM_FAMILY_NAME))
    var span_stack = List[FontFamilyName]()
    span_stack.append(named("SpanColor"))
    span_stack.append(named(PLATFORM_FAMILY_NAME))
    var selected: List[String] = ["SpanColor"]

    var text = chrs(0x274C, 0x274C, 0x2600, 0xFE0F)
    var g1 = len(chr(0x274C).as_bytes())
    var g2 = g1 + len(chr(0x274C).as_bytes())
    var tl = len(text.as_bytes())
    var graphemes: List[UInt32] = [0, UInt32(g1), UInt32(g2)]
    var unit_starts: List[UInt32] = [0, UInt32(g2)]
    var span_families = List[FamilyRange]()
    span_families.append(FamilyRange(g2, tl, span_stack.copy()))
    var routed = List[RoutedEmoji]()
    routed.append(RoutedEmoji(0, g1, EmojiScopeStack.base()))
    routed.append(RoutedEmoji(g1, g2, EmojiScopeStack.mono()))
    routed.append(RoutedEmoji(g2, tl, EmojiScopeStack.span(0, False, selected)))
    var empty = List[String]()
    var scope = build_platform_family_scope(
        text, sans, mono, False, List[Span](), span_families, routed, Optional[String](), empty, empty
    )
    var chunks_o = scope.split_grapheme_families(Optional[Int](0), tl, graphemes)
    assert_true(Bool(chunks_o))
    var chunks = chunks_o.take()
    assert_equal(len(chunks), 3)

    var run = PlatformText(text, 16.0, 400.0, False, False, Optional[String]("en"), unit_starts, graphemes)
    var store = DirectStore()
    var scratch = ShapeScratch()
    var m = FamMeasure()
    var out = List[PlatformGlyph]()
    shape_with_families(
        run, scope.resolve(Optional[Int](0), tl), Optional[List[Tuple[Int, Int, String]]](chunks^), 0, scratch, store, m, out
    )
    ref calls = m.inner
    assert_equal(calls.calls, 3)
    assert_equal(calls.texts[0], chr(0x274C))
    assert_true(calls.fonts[0].endswith('emoji, "InterVariable", system-ui, sans-serif'))
    assert_equal(calls.texts[1], chr(0x274C))
    assert_true(calls.fonts[1].endswith('emoji, "OpenMono", ui-monospace, monospace'))
    assert_equal(calls.texts[2], chrs(0x2600, 0xFE0F))
    assert_true(calls.fonts[2].endswith('"SpanColor", emoji, system-ui, sans-serif'))
    assert_equal(len(out), 3)
    assert_true(advances(out) == f32s(14.0, 18.0, 24.0))
    assert_true(out[0].id != out[1].id)
    assert_equal(store.units.get(out[0].id).value().family, 'emoji, "InterVariable", system-ui, sans-serif')
    assert_equal(store.units.get(out[1].id).value().family, 'emoji, "OpenMono", ui-monospace, monospace')
    assert_equal(store.units.get(out[2].id).value().family, '"SpanColor", emoji, system-ui, sans-serif')


def codepoint_offsets(text: String) -> List[UInt32]:
    var l = List[UInt32]()
    var pos = 0
    for c in text.codepoints():
        l.append(UInt32(pos))
        pos += len(String(c).as_bytes())
    return l^


def test_shape_with_snaps_fractional_cjk_weights_for_measure_and_raster_key() raises:
    var texts: List[String] = ["中文", "中文", "。", "Hello", "Hello"]
    var langs: List[String] = ["en", "zh-CN", "ja", "zh-CN", "en"]
    var weights: List[Float32] = [440.0, 530.0, 440.0, 440.0, 530.0]
    var exp_w: List[Int] = [400, 500, 400, 440, 530]
    var exp_font: List[String] = [
        "400 16px system-ui, sans-serif",
        "500 16px system-ui, sans-serif",
        "400 16px system-ui, sans-serif",
        "440 16px system-ui, sans-serif",
        "530 16px system-ui, sans-serif",
    ]
    var store = DirectStore()
    var scratch = ShapeScratch()
    for k in range(5):
        var graphemes = codepoint_offsets(texts[k])
        var run = PlatformText(texts[k], 16.0, weights[k], False, False, Optional[String](langs[k]), [UInt32(0)], graphemes)
        var m = TestMeasure(K_CONST16)
        var out = List[PlatformGlyph]()
        shape_with(run, "system-ui, sans-serif", 0, scratch, store, m, out)
        scratch.clear_and_trim()
        assert_equal(m.fonts[len(m.fonts) - 1], exp_font[k])
        assert_true(len(out) > 0)
        for g in out:
            var unit = store.units.get(g.id).value().copy()
            assert_equal(unit.weight, exp_w[k])
            assert_equal(format_canvas_font(16.0, unit.weight, unit.italic, unit.family), exp_font[k])

    var graphemes = codepoint_offsets("中文")
    var run = PlatformText("中文", 16.0, 400.0, False, False, Optional[String]("en"), [UInt32(0)], graphemes)
    var m = TestMeasure(K_CONST16)
    var out = List[PlatformGlyph]()
    shape_with(run, "system-ui, sans-serif", 0, scratch, store, m, out)
    assert_equal(m.calls, 0)


def test_overwrite_keeps_slot_and_enforces_caps_and_clears_fonts() raises:
    var cache = WidthCache()
    var f = String("400 14px sans-serif")
    cache.insert(f, False, "en", "ab", cw(f32s(5.0, 10.0)))
    cache.insert(f, False, "en", "ab", cw(f32s(3.0, 6.0, 9.0)))
    assert_true(bget(cache, f, False, "en", "ab").value().as_list() == f32s(3.0, 6.0, 9.0))
    assert_equal((cache.entries, cache.total_prefixes, len(cache.keys)), (1, 3, 1))

    for i in range(1, MAX_WIDTH_CACHE_ENTRIES):
        cache.insert(f, False, "en", "e" + String(i), CachedWidths.Single(1.0))
    assert_equal(cache.entries, MAX_WIDTH_CACHE_ENTRIES)
    cache.insert(f, False, "en", "ab", CachedWidths.Single(7.0))
    assert_equal(cache.entries, MAX_WIDTH_CACHE_ENTRIES)
    assert_true(bget(cache, f, False, "en", "ab").value() == CachedWidths.Single(7.0))

    var pcache = WidthCache()
    var chunk = List[Float32]()
    for _ in range(MAX_SINGLE_CACHED_PREFIXES):
        chunk.append(1.0)
    var fit = MAX_WIDTH_CACHE_PREFIXES // MAX_SINGLE_CACHED_PREFIXES
    for i in range(fit - 1):
        pcache.insert(f, False, "en", "w" + String(i), cw(chunk))
    var tail = List[Float32]()
    for _ in range(MAX_SINGLE_CACHED_PREFIXES - 1):
        tail.append(1.0)
    pcache.insert(f, False, "en", "tail", cw(tail))
    pcache.insert(f, False, "en", "one", CachedWidths.Single(1.0))
    assert_equal((pcache.entries, pcache.total_prefixes), (fit + 1, MAX_WIDTH_CACHE_PREFIXES))
    pcache.insert(f, False, "en", "one", cw(f32s(1.0, 2.0)))
    assert_equal((pcache.entries, pcache.total_prefixes, len(pcache.keys)), (1, 2, 1))
    assert_true(bget(pcache, f, False, "en", "one").value().as_list() == f32s(1.0, 2.0))


def test_font_key_buckets_isolate_distinct_keys_and_digest_collisions() raises:
    var cache = WidthCache()
    var fa = String("400 16px sans-serif")
    var fb = String("400 16px serif")
    # Seed a synthetic outer-digest collision pointing `digest(kb)` at `ka`.
    var digest_b = font_digest(fb, False, "en")
    var bucket_a = Dict[String, CachedWidths]()
    bucket_a["a"] = CachedWidths.Single(5.0)
    cache.keys.append(FontKey(fa, False, "en"))
    cache.buckets.append(bucket_a^)
    cache.by_font[digest_b] = [0]
    cache.entries = 1
    cache.total_prefixes = 1

    cache.insert(fb, False, "en", "b", CachedWidths.Single(9.0))
    cache.insert(fa, True, "en", "c", CachedWidths.Single(11.0))
    cache.insert(fa, False, "fr", "d", CachedWidths.Single(13.0))
    assert_equal(len(cache.keys), 4)
    assert_true(cache.by_font[digest_b] == [0, 1])
    assert_true(bget(cache, fb, False, "en", "b").value() == CachedWidths.Single(9.0))
    assert_false(Bool(bget(cache, fb, False, "en", "a")))
    assert_true(bget(cache, fa, True, "en", "c").value() == CachedWidths.Single(11.0))
    assert_true(bget(cache, fa, False, "fr", "d").value() == CachedWidths.Single(13.0))
    cache.sync_generation(1)
    assert_true(len(cache.keys) == 0 and len(cache.by_font) == 0)
    assert_equal((cache.entries, cache.total_prefixes), (0, 0))


def test_write_canvas_font_matches_format_canvas_font() raises:
    var inf = Float32(3.0e38) * Float32(10.0)
    var sizes: List[Float32] = [inf - inf, -inf, inf, -12.0, -0.0, 0.0, 1.1754944e-38, 12.5, 14.0, 16.0, 96.75]
    var weights: List[Int] = [0, 1, 100, 400, 440, 700, 1000, 2000]
    var families: List[String] = ["", "   ", "\t\n\u00A0", "sans-serif", "  serif  ", '"Inter", system-ui, sans-serif']
    for size in sizes:
        for w in weights:
            for it in range(2):
                for fam in families:
                    assert_equal(
                        write_canvas_font(size, w, it == 1, fam), format_canvas_font(size, w, it == 1, fam)
                    )
    var scratch = ShapeScratch()
    scratch.font_buf = write_canvas_font(16.0, 400, False, "sans-serif")
    assert_equal(scratch.font_buf, "400 16px sans-serif")
    scratch.clear_and_trim()
    assert_equal(len(scratch.font_buf.as_bytes()), 0)


def test_ascii_fast_path_and_monotonic_cursor_handle_edges() raises:
    for b in range(128):
        assert_false(joins(UInt32(b)) or isolates_graphemes(UInt32(b)))

    var store = DirectStore()
    var scratch = ShapeScratch()
    var vt = shape_run("A\x0b", [UInt32(0)], [UInt32(0), UInt32(1)], False, "en", store, scratch, K_CONST8)
    assert_equal(len(vt.glyphs), 2)
    assert_true(vt.glyphs[0].id != BLANK)
    assert_equal(vt.glyphs[1].id, BLANK)

    var all8: List[UInt32] = [0, 1, 2, 3, 4, 5, 6, 7]
    var sub = shape_run("abcdefgh", [UInt32(3), UInt32(6)], all8, False, "en", store, scratch, K_LEN7)
    assert_true(sub.recorded == sl("d", "de", "def", "g", "gh"))
    assert_equal(len(sub.glyphs), 5)

    var five: List[UInt32] = [0, 1, 2, 3, 4]
    var dups: List[UInt32] = [0, 2, 2]
    var dup = shape_run("AV To", dups, five, False, "en", store, scratch, K_DUP)
    assert_equal(len(dup.unexpected), 0)
    assert_true(dup.recorded == sl("A", "AV", " ", " T", " To"))
    assert_true(advances(dup.glyphs) == f32s(10.0, -2.0, 4.0, 8.0, 7.0))

    var warm = shape_run("AV To", dups, five, False, "en", store, scratch, K_FAIL)
    assert_equal(warm.calls, 0)
    assert_equal(len(warm.unexpected), 0)
    assert_true(warm.glyphs == dup.glyphs)


def test_run_units_dedup_and_scratch_reset() raises:
    """The behavioural part of `platform_face_tests.rs::shape_scratch_reuses_and_trims_capacity_across_reentry`
    (the rest asserts `Vec` capacities and the thread-local `ShapeScratchGuard` pool of the wasm
    `platform_face`, which have no counterpart)."""
    var text = String("")
    var ranges = List[Tuple[Int, Int]]()
    var scratch = ShapeScratch()
    for i in range(128):
        var start = len(text.as_bytes())
        text += String(i)
        ranges.append((start, len(text.as_bytes())))
        text += " "
    var dup_start = len(text.as_bytes())
    text += "0"
    var dup_end = len(text.as_bytes())
    for i in range(128):
        scratch.run_units.insert(text, ranges[i][0], ranges[i][1], 1, WidthSource.Measured(i))
    var seg = String(unsafe_from_utf8=text.as_bytes()[dup_start:dup_end])
    assert_true(scratch.run_units.get(text, seg, 1).value() == WidthSource.Measured(0))
    assert_false(Bool(scratch.run_units.get(text, seg, 2)))
    assert_equal(len(scratch.run_units.entries), 128)
    scratch.clear_and_trim()
    assert_equal(len(scratch.run_units.entries), 0)
    assert_false(Bool(scratch.run_units.get(text, seg, 1)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
