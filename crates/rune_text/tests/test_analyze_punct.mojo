# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze_punct_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parity tests comparing the extended ASCII+punct/isolate fast paths against the full analyzer.

Not ported: the `line_bounds.capacity() == 0` and `bidi.levels.capacity() == 0` assertions of the
markdown-shapes test (Rust allocation counts; Mojo lists do not expose the same capacity contract)
and `TextScanFlags::scan` (layout/shape/prepare, a later step): `scan_hint` is its equivalent here."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.break_override import chromium_break_override
from rune_unicode.script import Script
from rune_text.bidi_unicode import Whitespace, EmojiSegmentationCategory
from rune_text.bidi_ascii import (
    UI_PUNCT_COUNT, PUNCT_COUNT, punct_char, is_plain_ascii_bytes,
)
from rune_text.analyze_core import (
    Analyzer, Analysis, AnalysisMode, LineBreakConfig, LineBreakStrictness,
    WordBreakMode, NoWrapRange, CharInfo, ascii_base_info, compute_ascii_base_info,
    latin_ascii_info, ascii_wb, ascii_is_word_boundary, WB_OTHER, WB_LF, WB_NUMERIC,
    WB_ALETTER, F_GRAPHEME_START, F_WORD_BOUNDARY, F_SOFT_WRAP,
    F_L1_RESETTABLE, F_L1_X9_TRANSPARENT, FF_GRAPHEME_START, FF_WORD_BOUNDARY,
    FF_SOFT_WRAP, FF_L1_RESETTABLE, FF_L1_X9_TRANSPARENT, FlagByte,
)
from rune_text.analyze_punct import (
    ascii_pair_wb, chromium_break_override_ascii, extend_printable_ascii_tail_into,
    fast_ext_lb, scan_printable_ascii_prefix, FLB_COUNT, WB_ASCII_COUNT, materialize_info,
)
from rune_text.analyze import analyze_with, analyze_with_hint_with, scan_hint, AnalysisScanHint
from rune_unicode.utf8 import encode_all
from rune_text.tests.analyze_test_util import (
    NoDict, infos_equal, levels_equal, paras_equal, no_ranges, run_oracle, assert_same,
    assert_parity, an_nd, an_hint_nd,
)

comptime LTR = BaseDirection.Ltr
comptime AUTO = BaseDirection.Auto
comptime RTL = BaseDirection.Rtl


def rep(s: String, n: Int) -> String:
    var r = String()
    for _ in range(n):
        r += s
    return r


def dflt() -> LineBreakConfig:
    return LineBreakConfig.default()


def dirs3() -> List[BaseDirection]:
    return [LTR, AUTO, RTL]


def test_extended_scalars_and_edge_cases_match_full_oracle() raises:
    var fast = Analyzer()
    var oracle = Analyzer()
    var samples = List[String]()
    samples.append("\u202f")
    samples.append("\u200b")
    samples.append("\u2066")
    samples.append("\u2069")
    samples.append("\u202f\u200b\u2066\u2069")
    samples.append("a\u2069b")
    samples.append("\u2069\u2069   ")
    samples.append("\u2066a")
    samples.append("\u2066\u2066a")
    samples.append("\u2066a\u2069\u2069b")
    samples.append("\u2066a \u2069\u2066b")
    samples.append("\u2066\u200ba\u2069")
    samples.append("\u2066a   \u2069")
    samples.append("\u2066a\u200b   \n")
    samples.append("\u2066a \u200b \r\n")
    samples.append("\u2066a\u202f \r")
    samples.append("\u2066\u200b   ")
    samples.append("\u200b   \r\u2066a\u2069")
    samples.append("\u2066a \u200b\u2069")
    samples.append("\u2066a\u2069\nb")
    samples.append("\r\u2066\n")
    samples.append("\r\u200b\n")
    samples.append("\u202f\u202f\u2066123\u2069\u202f\u202f")
    samples.append(" \u2066 ")
    samples.append("  \u2066  ")
    samples.append(" \u2066  ")
    samples.append("\u2066  ")
    samples.append("a.\u2066b")
    samples.append("a.\u2066!")
    samples.append("a.\u2066")
    samples.append("a\u2066.\u2066b")
    samples.append("1\u2066.\u20662")
    samples.append("a'\u2066b")
    samples.append("a:\u2066b")
    samples.append("a\u00b7\u2066b")
    samples.append("a\u202fb")
    samples.append("\u202f\u2066123\u2069\u202f")
    samples.append("a-\u2066b")
    samples.append(" -\u2066b")
    samples.append("a-\u20661")
    samples.append("-\u2066\u202f")
    samples.append("|\u202f")
    samples.append("\u2013\u202f")
    samples.append("$(\u20661)")
    samples.append("$(\u2066.1)")
    samples.append("$(\u2066a)")
    samples.append("$\u2066(1)")
    samples.append("$\u2066(.1)")
    samples.append("$\u2066(a)")
    samples.append("\u200b\u202f")
    samples.append("\u200b\u200b")
    samples.append("\u200b\u2066a")
    samples.append("\u2026\u2066\u2026")
    samples.append("\u2014\u2066\u2014")
    samples.append(" \u20661.0\u2069:")
    samples.append("(\u200b\u2066\u202fx\u202f\u2069\u200b)")
    samples.append("a/\u2066b")
    samples.append("a.\u20662")
    samples.append("a)\u2066%")
    samples.append("1)\u2066%")
    samples.append("\u2018\u2066a\u2069\u2019")
    samples.append("a \u00b7 b \u2014 c\u2026")
    for si in range(len(samples)):
        var text = samples[si]
        for d in dirs3():
            for bol in [False, True]:
                for nw in [False, True]:
                    assert_parity(fast, oracle, text, d, AnalysisMode(bol, nw), dflt(), no_ranges(), True)
        for st in [LineBreakStrictness.Strict, LineBreakStrictness.Normal, LineBreakStrictness.Loose, LineBreakStrictness.Anywhere]:
            for wb in [WordBreakMode.Normal, WordBreakMode.BreakAll, WordBreakMode.KeepAll]:
                for cj in [False, True]:
                    var cfg = LineBreakConfig(st, wb, cj)
                    var hit = st != LineBreakStrictness.Anywhere and wb == WordBreakMode.Normal
                    assert_parity(fast, oracle, text, LTR, AnalysisMode.default(), cfg, no_ranges(), hit)
    assert_true(fast.fast_punct_lb_fallbacks > 0, "expected rare contextual pairs to exercise lb_iter")

    var out = Analysis()
    an_nd(fast, "\u2066\u200ba\u2069", LTR, AnalysisMode.default(), dflt(), no_ranges(), out)
    var want1: List[UInt8] = [0, 0, 2, 0]
    assert_equal(len(out.levels), 4)
    for i in range(4):
        assert_equal(out.levels[i].value, want1[i])
    an_nd(fast, "\u2066a   \u2069", LTR, AnalysisMode.default(), dflt(), no_ranges(), out)
    var want2: List[UInt8] = [0, 2, 0, 0, 0, 0]
    assert_equal(len(out.levels), 6)
    for i in range(6):
        assert_equal(out.levels[i].value, want2[i])
    an_nd(fast, "a\u2069b", LTR, AnalysisMode.default(), dflt(), no_ranges(), out)
    assert_equal(len(out.levels), 0)

    var rejected: List[String] = ["", "a\tb\u2066c\u2069", "\u2067a\u2069", "\u2060a", "caf\u00e9"]
    for ri in range(len(rejected)):
        for nw in [False, True]:
            assert_parity(fast, oracle, rejected[ri], LTR, AnalysisMode(False, nw), dflt(), no_ranges(), False)


def test_lri_nesting_past_max_depth_and_no_wrap_ranges_match_oracle() raises:
    var fast = Analyzer()
    var oracle = Analyzer()
    for depth in [1, 2, 61, 62, 63, 64, 125, 130]:
        var lri = rep("\u2066", depth)
        var pdi = rep("\u2069", depth)
        var texts: List[String] = [lri + "a" + pdi, lri + "a " + pdi + "b", lri + "a", lri]
        for ti in range(len(texts)):
            for d in dirs3():
                for nw in [False, True]:
                    assert_parity(fast, oracle, texts[ti], d, AnalysisMode(False, nw), dflt(), no_ranges(), True)
    var text = String("a \u2066\u202fcode\u202f\u2069 \u200bb \u2014 c")
    var tlen = text.byte_length()
    var cases = List[List[NoWrapRange]]()
    cases.append(List[NoWrapRange]())
    cases.append([NoWrapRange(0, tlen)])
    cases.append([NoWrapRange(1, 4), NoWrapRange(4, 10)])
    cases.append([NoWrapRange(2, 20)])
    cases.append([NoWrapRange(10, 22), NoWrapRange(0, 12), NoWrapRange(5, 5), NoWrapRange(9, 3), NoWrapRange(18, 9223372036854775807)])
    for ci in range(len(cases)):
        assert_parity(fast, oracle, text, LTR, AnalysisMode.default(), dflt(), cases[ci], True)


def test_markdown_inline_code_shapes_avoid_lb_and_bidi_fallbacks() raises:
    var shapes = List[String]()
    shapes.append("Paragraph \u20661.0\u2069 describes the key invariants for \u2066\u202f\u202f\u2066subsystem_1\u2069\u202f\u202f\u2069 including incremental layout, \u2066reference links\u2069, \u2066\u202f\u202f\u2066inline_code_token_0\u2069\u202f\u202f\u2069, and bounded caches.")
    shapes.append("Item \u20661.a\u2069: validate \u2066\u202f\u202f\u2066FrameBudget\u2069\u202f\u202f\u2069 and \u2066\u202f\u202f\u2066CacheLimit\u2069\u202f\u202f\u2069 on every state transition.")
    shapes.append("Item \u20661.c\u2069: track \u2066\u202f\u202f\u2066layout_pass\u2069\u202f\u202f\u2069, \u2066\u202f\u202f\u2066paint_pass\u2069\u202f\u202f\u2069, and \u2066\u202f\u202f\u2066text_shape\u2069\u202f\u202f\u2069 counts per commit.")
    shapes.append("\u2066\u202f\u202f\u2066subsystem_1\u2069\u202f\u202f\u2069")
    shapes.append("(\u200b\u2066\u202f\u202f\u2066code\u2069\u202f\u202f\u2069\u200b)")
    var oracle = Analyzer()
    for i in range(len(shapes)):
        var fast = Analyzer()
        assert_parity(fast, oracle, shapes[i], LTR, AnalysisMode.default(), dflt(), no_ranges(), True)
        assert_equal(fast.fast_punct_hits, 1)
        assert_equal(fast.fast_punct_lb_fallbacks, 0)


def test_deterministic_prng_fuzz_matches_full_oracle() raises:
    var alphabet = List[UInt32]()
    var base = String("a1_ \r\n()}\"'-|!,.:/$%")
    for c in base.codepoints():
        alphabet.append(c.to_u32())
    for s in range(PUNCT_COUNT):
        alphabet.append(punct_char(s))
    for _ in range(4):
        for s in range(UI_PUNCT_COUNT, PUNCT_COUNT):
            alphabet.append(punct_char(s))
    var seed = UInt64(0x9E3779B97F4A7C15)
    var fast = Analyzer()
    var oracle = Analyzer()
    var dirs = dirs3()
    var stricts = [LineBreakStrictness.Strict, LineBreakStrictness.Normal, LineBreakStrictness.Loose]
    for cs in range(2000):
        var cps = List[UInt32]()
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        var length = Int(seed % 20) + 1
        var non_ascii = False
        for _ in range(length):
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            var c = alphabet[Int(seed % UInt64(len(alphabet)))]
            if c >= 0x80:
                non_ascii = True
            cps.append(c)
        var cfg = LineBreakConfig(stricts[(cs // 3) % 3], WordBreakMode.Normal, (cs % 5) == 0)
        assert_parity(
            fast, oracle, encode_all(cps), dirs[cs % 3],
            AnalysisMode((cs % 11) == 0, (cs % 7) == 0), cfg, no_ranges(), non_ascii,
        )


def test_single_pass_rollback_leaves_zero_stale_state_on_reused_analysis() raises:
    var fast = Analyzer()
    var oracle = Analyzer()
    var got = Analysis()
    var rejected = List[String]()
    rejected.append("\u202fabc\u4e2ddef")
    rejected.append("\u2066abc\u4e2ddef")
    rejected.append("\u2066abc\tdef")
    rejected.append("\u2066abc\x7fdef")
    rejected.append("\u2066abc\x0bdef")
    rejected.append("\u2066a\u2069\n\u4e2d")
    rejected.append("\u2014abc\u00e9")
    rejected.append("a\tb")
    rejected.append("abc\0\u202f")
    rejected.append(rep("word ", 20) + "\u2066" + rep("code ", 20) + "\u4e2dtail")
    for ri in range(len(rejected)):
        var text = rejected[ri]
        for d in dirs3():
            for nw in [False, True]:
                var mode = AnalysisMode(False, nw)
                an_nd(fast, "\u2066dirty\u2069\n\u0645\u0631\u062d\u0628\u0627", RTL, AnalysisMode.default(), dflt(), no_ranges(), got)
                var before = fast.fast_punct_hits
                an_nd(fast, text, d, mode, dflt(), no_ranges(), got)
                assert_equal(fast.fast_punct_hits, before)
                var want = Analysis()
                run_oracle(oracle, text, d, mode, dflt(), no_ranges(), want)
                assert_false(got.is_plain_ascii)
                assert_false(got.is_plain_ascii_or_ui_punct)
                assert_equal(got.analyzed_text_len.value(), text.byte_length())
                assert_same(got, want, text)
    var cfgs = List[LineBreakConfig]()
    cfgs.append(LineBreakConfig(LineBreakStrictness.Anywhere, WordBreakMode.Normal, False))
    cfgs.append(LineBreakConfig(LineBreakStrictness.Normal, WordBreakMode.BreakAll, False))
    cfgs.append(LineBreakConfig(LineBreakStrictness.Normal, WordBreakMode.KeepAll, False))
    var ts: List[String] = ["a \u2014 b", "a \u202f b", "\u202fabc\u4e2d", "a\tb"]
    for ci in range(len(cfgs)):
        for ti in range(len(ts)):
            assert_parity(fast, oracle, ts[ti], LTR, AnalysisMode.default(), cfgs[ci], no_ranges(), False)


def _ref_fast_ext_lb(eff: Int, cur: Int, loose: Bool) -> Optional[Bool]:
    if cur == 2:
        return Optional[Bool](False)
    if eff == 2:
        return Optional[Bool](True)
    if cur == 11:
        return Optional[Bool](False)
    if eff == 3 or eff == 5 or eff == 6:
        return Optional[Bool](False)
    if cur == 3:
        return Optional[Bool](eff == 7)
    if cur == 6 or cur == 10 or cur == 7:
        return Optional[Bool](False)
    if cur == 8:
        return Optional[Bool](loose and eff == 8)
    if cur == 9:
        return Optional[Bool](eff != 9)
    if eff == 4:
        return Optional[Bool](False)
    return None


def test_lookup_tables_and_plain_ascii_scanner_match_reference() raises:
    var oracle = Analyzer()
    var dyn_mask = F_GRAPHEME_START | F_WORD_BOUNDARY | F_SOFT_WRAP
    for b in range(128):
        var got = ascii_base_info(UInt8(b))
        var computed = compute_ascii_base_info(UInt8(b))
        assert_true(got.same_as(computed))
        var full = Analysis()
        run_oracle(oracle, encode_all([UInt32(b)]), LTR, AnalysisMode.default(), dflt(), no_ranges(), full)
        var r = full.info[0]
        assert_true(got.script == r.script and got.whitespace == r.whitespace and got.emoji_cat == r.emoji_cat, "base info " + String(b))
        assert_equal(got.flags, r.flags & ~dyn_mask, "flags for " + String(b))
        if (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
            var lat = latin_ascii_info()
            assert_equal(lat.flags, got.flags | F_GRAPHEME_START)
    var pps: List[UInt32] = [0, 97, 57, 32, 45, 0x2066]
    for b in range(0x20, 0x7F):
        for a in range(0x20, 0x7F):
            for pi in range(len(pps)):
                var pp = pps[pi]
                var want = chromium_break_override(pp, UInt32(b), UInt32(a))
                if b != 32 and a != 32:
                    assert_true(Bool(want), "missing override")
                var pa = (pp >= 48 and pp <= 57) or (pp >= 65 and pp <= 90) or (pp >= 97 and pp <= 122)
                var wv = False
                if want:
                    wv = want.value()
                assert_equal(chromium_break_override_ascii(pa, UInt8(b), UInt8(a)), wv)
    for e in range(FLB_COUNT):
        for c in range(FLB_COUNT):
            for loose in [False, True]:
                var g = fast_ext_lb(UInt8(e), UInt8(c), loose)
                var w = _ref_fast_ext_lb(e, c, loose)
                assert_equal(Bool(g), Bool(w), "FAST_EXT_LB presence")
                if g:
                    assert_equal(g.value(), w.value())
    var empty = List[UInt8]()
    assert_true(is_plain_ascii_bytes(Span(empty)))
    for length in range(1, 26):
        for fill in [UInt8(0x20), UInt8(97), UInt8(0x7E)]:
            var buf = List[UInt8](length=length, fill=fill)
            assert_true(is_plain_ascii_bytes(Span(buf)))
            for pos in [0, length // 2, length - 1]:
                for b in range(256):
                    buf[pos] = UInt8(b)
                    var want = (b >= 0x20 and b <= 0x7E) or b == 13 or b == 10
                    assert_equal(is_plain_ascii_bytes(Span(buf)), want)
                buf[pos] = fill
    var fast = Analyzer()
    var texts: List[String] = [
        "hello world", "a-1 -1  -1 9-0", "line1\r\nline2\nline3\r",
        "Section 123: Subsystem (Design) & [Invariants]?", "a.b, c:d; e'f \"g\" 1,234.56",
    ]
    for ti in range(len(texts)):
        assert_parity(fast, oracle, texts[ti], LTR, AnalysisMode.default(), dflt(), no_ranges(), False)


def _wb_ref(code: UInt8, pp: UInt8, p: UInt8, c: UInt8, n: UInt8) -> Bool:
    if code == 0:
        return False
    if code == 1:
        return True
    if code == 2:
        return pp != c
    return n != p


def test_ascii_pair_wb_break_rows() raises:
    for pp in range(WB_ASCII_COUNT):
        for p in range(WB_ASCII_COUNT):
            for c in range(WB_ASCII_COUNT):
                for n in range(WB_ASCII_COUNT):
                    var want = ascii_is_word_boundary(UInt8(pp), UInt8(p), UInt8(c), UInt8(n))
                    var code = ascii_pair_wb(UInt8(p), UInt8(c))
                    assert_true(code <= 3)
                    assert_equal(_wb_ref(code, UInt8(pp), UInt8(p), UInt8(c), UInt8(n)), want)


def test_scan_printable_ascii_prefix() raises:
    var e = List[UInt8]()
    assert_equal(scan_printable_ascii_prefix(Span(e), 0), 0)
    var specials: List[UInt8] = [0x00, 9, 10, 13, 0x1F, 0x20, 0x7E, 0x7F, 0x80, 0xE2, 0xFF]
    for length in range(1, 26):
        var buf = List[UInt8](length=length, fill=UInt8(120))
        assert_equal(scan_printable_ascii_prefix(Span(buf), 0), length)
        for pos in range(length):
            for si in range(len(specials)):
                var b = specials[si]
                buf[pos] = b
                var want = length if (b >= 0x20 and b <= 0x7E) else pos
                assert_equal(scan_printable_ascii_prefix(Span(buf), 0), want)
            buf[pos] = 120


def test_all_128x128_pairs_parity() raises:
    var fast = Analyzer()
    var oracle = Analyzer()
    var mode = AnalysisMode.default()
    var lb = dflt()
    var afters_bytes = List[List[UInt8]]()
    var afters_wb = List[UInt8]()
    afters_bytes.append(List[UInt8]())
    afters_wb.append(WB_OTHER)
    afters_bytes.append([UInt8(10)])
    afters_wb.append(WB_LF)
    afters_bytes.append([UInt8(0xE2), UInt8(0x81), UInt8(0xA9), UInt8(48)])
    afters_wb.append(WB_NUMERIC)
    afters_bytes.append([UInt8(0xE2), UInt8(0x81), UInt8(0xA9), UInt8(97)])
    afters_wb.append(WB_ALETTER)
    for b in range(128):
        var b_plain = (b >= 0x20 and b <= 0x7E) or b == 13 or b == 10
        for a in range(128):
            var pair = encode_all([UInt32(b), UInt32(a)])
            assert_parity(fast, oracle, pair, LTR, mode, lb, no_ranges(), False)
            var a_plain = (a >= 0x20 and a <= 0x7E) or a == 13 or a == 10
            var iso = encode_all([UInt32(0x2066), UInt32(b), UInt32(a), UInt32(0x2069)])
            assert_parity(fast, oracle, iso, LTR, mode, lb, no_ranges(), b_plain and a_plain)
            if b >= 0x20 and b <= 0x7E and a >= 0x20 and a <= 0x7E:
                for pp_alnum in [False, True]:
                    var pp = UInt32(97) if pp_alnum else UInt32(0)
                    var ov = chromium_break_override(pp, UInt32(b), UInt32(a))
                    var want_sw = ov.value() if ov else False
                    assert_equal(chromium_break_override_ascii(pp_alnum, UInt8(b), UInt8(a)), want_sw)
                    if b == 32:
                        assert_equal(want_sw, a != 32)
                    elif (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
                        assert_false(want_sw)
                    for pp_wb in [WB_OTHER, WB_ALETTER, WB_NUMERIC]:
                        for ai in range(len(afters_bytes)):
                            # bytes = [a] + after
                            var all_b = List[UInt8]()
                            all_b.append(UInt8(a))
                            for k in range(len(afters_bytes[ai])):
                                all_b.append(afters_bytes[ai][k])
                            var got_tail = List[CharInfo]()
                            var g_pp = pp_wb
                            var g_p = ascii_wb(UInt8(b))
                            extend_printable_ascii_tail_into(got_tail, Span(all_b), 0, 1, UInt8(b), pp_alnum, g_pp, g_p)
                            var want_wb = ascii_is_word_boundary(pp_wb, ascii_wb(UInt8(b)), ascii_wb(UInt8(a)), afters_wb[ai])
                            var wi = ascii_base_info(UInt8(a))
                            wi.flags |= F_GRAPHEME_START
                            if want_wb:
                                wi.flags |= F_WORD_BOUNDARY
                            if want_sw:
                                wi.flags |= F_SOFT_WRAP
                            assert_equal(len(got_tail), 1)
                            assert_true(got_tail[0].same_as(wi), "tail mismatch")
                            assert_equal(g_pp, ascii_wb(UInt8(b)))
                            assert_equal(g_p, ascii_wb(UInt8(a)))
    var more: List[String] = [
        "1.\u20690", "a.\u2069b", " \u2066 ", "\u2066a-1 -1  -1\u2069",
        "\u2066\u202Fa\u200Bb\u202F\u2069", "a\u2066'b", "\r\n-1", "a.\nb",
    ]
    for i in range(len(more)):
        var t = more[i]
        var is_ascii = True
        for cp in t.codepoints():
            if cp.to_u32() >= 0x80:
                is_ascii = False
        assert_parity(fast, oracle, t, LTR, mode, lb, no_ranges(), not is_ascii)


def _same_analysis(a: Analysis, b: Analysis, text: String) raises:
    assert_equal(a.is_plain_ascii, b.is_plain_ascii, text)
    assert_equal(a.is_plain_ascii_or_ui_punct, b.is_plain_ascii_or_ui_punct, text)
    assert_equal(a.analyzed_text_len.value(), b.analyzed_text_len.value(), text)
    assert_equal(a.l1_count, b.l1_count, text)
    assert_equal(a.isolate_count, b.isolate_count, text)
    assert_same(a, b, text)


def test_analyze_with_hint_and_multibyte_tail_match_unhinted() raises:
    var hinted = Analyzer()
    var plain = Analyzer()
    var oracle = Analyzer()
    var out_h = Analysis()
    var out_p = Analysis()
    var out_o = Analysis()
    var samples: List[String] = [
        "", "hello world 123", "ab-1 12-3 -1  -1 --1 a_b_1 a  b",
        "a.b a'b a:b 1,234.56 12;34 can't", "hello\nworld\r\nfoo",
        "Ran 1 command \u00B7 Read 2 files",
        "a\u2014b\u2013c\u2026\u2018d\u2019\u201Ce\u201D\u00D7f\u2022g",
        "100\u202Fms", "a\u200Bb", "\u2066code\u2069", "\u2066a\u2066b\u2069\u2069",
        "\u2069unpaired", "\u2066a\nb\u2069", "a\x01b", "a\x7Fb", "caf\u00E9",
        "\u05E9\u05DC\u05D5\u05DD \u05E2\u05D5\u05DC\u05DD", "abc \u05E9\u05DC\u05D5\u05DD def",
        "hi \U0001F680",
    ]
    var lbs = List[LineBreakConfig]()
    lbs.append(dflt())
    lbs.append(LineBreakConfig(LineBreakStrictness.Strict, WordBreakMode.Normal, False))
    lbs.append(LineBreakConfig(LineBreakStrictness.Loose, WordBreakMode.Normal, False))
    lbs.append(LineBreakConfig(LineBreakStrictness.Anywhere, WordBreakMode.Normal, False))
    lbs.append(LineBreakConfig(LineBreakStrictness.Normal, WordBreakMode.BreakAll, False))
    for si in range(len(samples)):
        var text = samples[si]
        var hint = scan_hint(text)
        for d in dirs3():
            for bol in [False, True]:
                for nw in [False, True]:
                    var mode = AnalysisMode(bol, nw)
                    for li in range(len(lbs)):
                        an_hint_nd(hinted, text, d, mode, lbs[li], no_ranges(), hint, out_h)
                        an_nd(plain, text, d, mode, lbs[li], no_ranges(), out_p)
                        _same_analysis(out_h, out_p, text)
        var ascii_only = True
        for cp in text.codepoints():
            if cp.to_u32() >= 0x80:
                ascii_only = False
        if text.byte_length() > 0 and ascii_only:
            an_hint_nd(hinted, text, LTR, AnalysisMode.default(), dflt(), no_ranges(), hint, out_h)
            out_o.clear()
            run_oracle(oracle, text, LTR, AnalysisMode.default(), dflt(), no_ranges(), out_o)
            assert_true(infos_equal(out_h.info, out_o.info), "full oracle " + text)
    # Tab-replaced strings: the hint says "no tab" for the replaced text.
    var origs: List[String] = ["a\tb\tc", "a\t\u2066b\u2069", "a\t\x01b", "\t\n"]
    for oi in range(len(origs)):
        var replaced = origs[oi].replace("\t", " ")
        var hint = scan_hint(replaced)
        an_hint_nd(hinted, replaced, LTR, AnalysisMode.default(), dflt(), no_ranges(), hint, out_h)
        an_nd(plain, replaced, LTR, AnalysisMode.default(), dflt(), no_ranges(), out_p)
        assert_true(infos_equal(out_h.info, out_p.info), origs[oi])
        assert_equal(out_h.is_plain_ascii, out_p.is_plain_ascii)


def test_compact_fast_flags_and_materialize_match_info_bit_for_bit() raises:
    var compact_a = Analyzer()
    var full_a = Analyzer()
    var out_c = Analysis()
    var out_f = Analysis()
    var cases = List[String]()
    cases.append("")
    cases.append("a")
    cases.append("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    cases.append("abcdefgh@ijklmno[pqrstuv`wxyzabcd{efghijkl~mnopqrst")
    cases.append("  alpha   beta-123  a-4  don't  foo_bar  1,234.56  ")
    cases.append("line1\r\nline2\nline3\r")
    cases.append("\u202f\u202f\u2066code_ident\u2069\u202f\u202f")
    cases.append("Before \u202f\u202f\u2066veryLongIdentifierName123\u2069\u202f\u202f\u200b, and bounded caches.")
    cases.append("\u2066a \u200b\u2069 \u200b\r\n\u2066b \u200b")
    cases.append("em\u2014dash en\u2013dash \u00b7 \u2022 2\u00d73 \u2026 \u2018q\u2019 \u201cd\u201d")
    cases.append("non-ascii fallback \u05e9\u05dc\u05d5\u05dd")
    for n in range(25):
        cases.append(rep("a", n) + " " + rep("Z", n) + "_" + rep("m", n) + "-1")
    var nwr: List[NoWrapRange] = [NoWrapRange(2, 12)]
    for ci in range(len(cases)):
        var text = cases[ci]
        var hint = scan_hint(text).with_compact(True)
        var tb = text.as_bytes()
        var nw = List[NoWrapRange]()
        if len(tb) >= 12 and (Int(tb[2]) & 0xC0) != 0x80 and (Int(tb[12]) & 0xC0 != 0x80 if len(tb) > 12 else True):
            nw = nwr.copy()
        for d in dirs3():
            for bol in [False, True]:
                var mode = AnalysisMode(bol, False)
                an_hint_nd(compact_a, text, d, mode, dflt(), nw, hint, out_c)
                an_nd(full_a, text, d, mode, dflt(), nw, out_f)
                assert_equal(out_c.char_len(), len(out_f.info), text)
                assert_true(levels_equal(out_c.levels, out_f.levels), "levels " + text)
                assert_equal(out_c.is_plain_ascii, out_f.is_plain_ascii)
                assert_equal(out_c.is_plain_ascii_or_ui_punct, out_f.is_plain_ascii_or_ui_punct)
                var expect_compact = text.byte_length() > 0 and (hint.is_plain_ascii or hint.is_plain_ascii_or_ext_punct) and (bol or d != RTL)
                assert_equal(len(out_c.fast_flags) != 0, expect_compact, "compact " + text)
                if expect_compact:
                    assert_equal(len(out_c.info), 0)
                    for i in range(len(out_c.fast_flags)):
                        var ff = out_c.fast_flags[i].v
                        var fl = out_f.info[i].flags
                        assert_equal((ff & FF_GRAPHEME_START) != 0, (fl & F_GRAPHEME_START) != 0)
                        assert_equal((ff & FF_WORD_BOUNDARY) != 0, (fl & F_WORD_BOUNDARY) != 0)
                        assert_equal((ff & FF_SOFT_WRAP) != 0, (fl & F_SOFT_WRAP) != 0)
                        assert_equal((ff & FF_L1_RESETTABLE) != 0, (fl & F_L1_RESETTABLE) != 0)
                        assert_equal((ff & FF_L1_X9_TRANSPARENT) != 0, (fl & F_L1_X9_TRANSPARENT) != 0)
                    materialize_info(out_c, text)
                    assert_equal(len(out_c.fast_flags), 0)
                assert_true(infos_equal(out_c.info, out_f.info), "mat " + text)
    out_c.clear()
    assert_true(len(out_c.fast_flags) == 0 and len(out_c.info) == 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
