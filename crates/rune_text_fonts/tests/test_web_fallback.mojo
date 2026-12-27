# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/web_fallback_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import GenericFamily
from rune_text_types.tt_span import Span
from rune_text_fonts.fonts_lazy_pua import FamilyRange
from rune_text_fonts.fonts_family_names import family_list_for
from rune_text_fonts.fonts_web_fallback import (
    DEFAULT_WEB_MONO,
    DEFAULT_WEB_SANS,
    PLATFORM_FAMILY_NAME,
    EmojiScopeStack,
    PlatformFamilyScope,
    RoutedEmoji,
    build_platform_family_scope,
    canvas_weight_for_run,
    format_canvas_font,
    format_css_family_stack,
    normalize_cjk_canvas_weight,
    web_default_families,
    web_slot_families,
)


def named(n: String) -> FontFamilyName:
    return FontFamilyName.named(n)


def generic(g: GenericFamily) -> FontFamilyName:
    return FontFamilyName.Generic(g)


def stack(*items: FontFamilyName) -> List[FontFamilyName]:
    var out = List[FontFamilyName]()
    for i in items:
        out.append(i.copy())
    return out^


def test_default_and_slot_families_reflect_embedded_fonts_mode() raises:
    var a = web_default_families(True, True)
    assert_equal(a[0], "Inter")
    assert_equal(a[1], "IBM Plex Mono")
    var b = web_default_families(True, False)
    assert_equal(b[1], DEFAULT_WEB_MONO)
    var c = web_default_families(False, True)
    assert_equal(c[0], DEFAULT_WEB_SANS)
    var d = web_default_families(False, False)
    assert_equal(d[0], DEFAULT_WEB_SANS)
    assert_equal(d[1], DEFAULT_WEB_MONO)

    var s1 = web_slot_families("Geist", "Geist Mono", True, True)
    assert_equal(s1[0], "Geist, Inter")
    assert_equal(s1[1], "Geist Mono, IBM Plex Mono")
    var s2 = web_slot_families("Geist", "Geist Mono", True, False)
    assert_equal(s2[1], "Geist Mono")
    var s3 = web_slot_families("Geist", "Geist Mono", False, True)
    assert_equal(s3[0], "Geist")
    assert_equal(s3[1], "Geist Mono, IBM Plex Mono")
    var s4 = web_slot_families("Geist, system-ui", "Geist Mono, ui-monospace", False, False)
    assert_equal(s4[0], "Geist, system-ui")
    assert_equal(s4[1], "Geist Mono, ui-monospace")


def test_web_platform_face_family_list_preserves_ui_monospace_without_falling_back_to_sans() raises:
    var web_default = family_list_for(DEFAULT_WEB_MONO, List[String](), "Inter", True)
    assert_equal(len(web_default), 2)
    assert_equal(format_css_family_stack(web_default, True), "ui-monospace, monospace")

    var web_custom = family_list_for("JetBrains Mono, ui-monospace", List[String](), "Inter", True)
    assert_equal(len(web_custom), 2)
    assert_equal(format_css_family_stack(web_custom, True), '"JetBrains Mono", ui-monospace, monospace')

    var headless = family_list_for(DEFAULT_WEB_MONO, List[String](), "Inter", False)
    assert_equal(len(headless), 2)
    assert_equal(format_css_family_stack(headless, False), 'monospace, "Inter", system-ui, sans-serif')


def test_css_family_stack_preserves_host_and_generic_families_and_appends_safe_tail() raises:
    assert_equal(
        format_css_family_stack(stack(named("Geist"), named("Inter"), named(PLATFORM_FAMILY_NAME)), False),
        '"Geist", "Inter", system-ui, sans-serif',
    )
    assert_equal(
        format_css_family_stack(
            stack(named("JetBrains Mono"), generic(GenericFamily.UiMonospace), named(PLATFORM_FAMILY_NAME)), True
        ),
        '"JetBrains Mono", ui-monospace, monospace',
    )
    assert_equal(
        format_css_family_stack(stack(named("Georgia"), generic(GenericFamily.Serif)), False),
        '"Georgia", serif, system-ui, sans-serif',
    )
    assert_equal(format_css_family_stack(List[FontFamilyName](), False), DEFAULT_WEB_SANS)
    assert_equal(format_css_family_stack(List[FontFamilyName](), True), DEFAULT_WEB_MONO)


def test_css_family_stack_deduplicates_keywords_and_escapes_unsafe_names() raises:
    var s = stack(
        named("  -apple-system "),
        named("BlinkMacSystemFont"),
        named("system-ui"),
        generic(GenericFamily.SystemUi),
        named('Weird "Font"\\\n;body{}'),
        named('weird "font"\\;body{}'),
    )
    assert_equal(
        format_css_family_stack(s, False),
        '-apple-system, BlinkMacSystemFont, system-ui, "Weird \\"Font\\"\\\\;body{}", sans-serif',
    )


def test_canvas_font_shorthand_clamps_weight_and_invalid_size() raises:
    assert_equal(
        format_canvas_font(15.0, 600, False, '"Geist", system-ui, sans-serif'), '600 15px "Geist", system-ui, sans-serif'
    )
    assert_equal(format_canvas_font(13.0, 400, True, DEFAULT_WEB_MONO), "italic 400 13px ui-monospace, monospace")
    assert_equal(format_canvas_font(Float32(3.0e38) * Float32(10.0), 0, False, ""), "1 14px system-ui, sans-serif")
    assert_equal(format_canvas_font(12.0, 2000, False, "serif"), "1000 12px serif")


def test_normalize_cjk_canvas_weight_snaps_to_nearest_hundred_away_from_400() raises:
    var cases: List[Tuple[Int, Int]] = [
        (0, 1), (50, 50), (100, 100), (340, 300), (350, 300), (360, 400), (400, 400), (440, 400), (449, 400),
        (450, 500), (460, 500), (500, 500), (530, 500), (549, 500), (550, 600), (600, 600), (700, 700), (900, 900),
        (950, 950), (1000, 1000), (2000, 1000),
    ]
    for c in cases:
        assert_equal(normalize_cjk_canvas_weight(c[0]), c[1])


def test_canvas_weight_for_run_snaps_only_cjk_runs() raises:
    for cjk in ["中文", "日本語カタカナ", "한국어", "。", "Ａ", "中文 hello"]:
        assert_equal(canvas_weight_for_run(440.0, String(cjk)), 400)
        assert_equal(canvas_weight_for_run(530.0, String(cjk)), 500)
    for non_cjk in ["", "Hello", "Café", "Привет", "مرحبا", "नमस्ते", "😀"]:
        assert_equal(canvas_weight_for_run(440.0, String(non_cjk)), 440)
        assert_equal(canvas_weight_for_run(530.0, String(non_cjk)), 530)
    var inf = Float32(3.0e38) * Float32(10.0)
    var nan = inf - inf
    assert_equal(canvas_weight_for_run(nan, "Hello"), 1)
    assert_equal(canvas_weight_for_run(nan, "中文"), 1)


def test_platform_family_scope_resolves_subslice_overrides_with_last_match_precedence() raises:
    var text = "Hello `code` and serif world"
    var starts: List[Int] = [6, 17, 17]
    var ends: List[Int] = [12, 22, 22]
    var css: List[String] = [
        '"JetBrains Mono", ui-monospace, monospace',
        '"Georgia", serif, system-ui, sans-serif',
        '"Newsreader", serif, system-ui, sans-serif',
    ]
    var scope = PlatformFamilyScope(len(text.as_bytes()), '"Geist", system-ui, sans-serif', starts, ends, css)
    assert_equal(scope.resolve(Optional[Int](0), 5), '"Geist", system-ui, sans-serif')
    assert_equal(scope.resolve(Optional[Int](6), 6), '"JetBrains Mono", ui-monospace, monospace')
    assert_equal(scope.resolve(Optional[Int](17), 5), '"Newsreader", serif, system-ui, sans-serif')
    assert_equal(scope.resolve(Optional[Int](23), 5), '"Geist", system-ui, sans-serif')
    # An unrelated string safely falls back to `default_css`.
    assert_equal(scope.resolve(None, 8), '"Geist", system-ui, sans-serif')


def test_build_platform_family_scope_prepends_emoji_for_routed_ranges_and_preserves_neighbors() raises:
    var sans = stack(named("InterVariable"), named(PLATFORM_FAMILY_NAME))
    var mono = stack(named("OpenMono"), generic(GenericFamily.UiMonospace), named(PLATFORM_FAMILY_NAME))
    var no_sf = List[FamilyRange]()
    var no_spans = List[Span]()
    var no_routed = List[RoutedEmoji]()
    var none_s = Optional[String]()
    var empty = List[String]()
    var base_sans = '"InterVariable", system-ui, sans-serif'
    var base_mono = '"OpenMono", ui-monospace, monospace'
    var emoji_sans = 'emoji, "InterVariable", system-ui, sans-serif'
    var emoji_mono = 'emoji, "OpenMono", ui-monospace, monospace'

    for text in ["\u2600", "\u2600\uFE0E"]:
        var t = String(text)
        var scope = build_platform_family_scope(t, sans, mono, False, no_spans, no_sf, no_routed, none_s, empty, empty)
        assert_equal(scope.resolve(Optional[Int](0), len(t.as_bytes())), base_sans)

    for text in ["\u2600\uFE0F", "1\uFE0F\u20E3"]:
        var t = String(text)
        var routed = List[RoutedEmoji]()
        routed.append(RoutedEmoji(0, len(t.as_bytes()), EmojiScopeStack.base()))
        var scope = build_platform_family_scope(t, sans, mono, False, no_spans, no_sf, routed, none_s, empty, empty)
        assert_equal(scope.resolve(Optional[Int](0), len(t.as_bytes())), emoji_sans)

    var cross = "\u274C"
    var cl = len(cross.as_bytes())
    var r1 = List[RoutedEmoji]()
    r1.append(RoutedEmoji(0, cl, EmojiScopeStack.base()))
    var mono_para = build_platform_family_scope(cross, mono, List[FontFamilyName](), True, no_spans, no_sf, r1, none_s, empty, empty)
    assert_equal(mono_para.resolve(Optional[Int](0), cl), emoji_mono)

    var in_mono = "a \u274C b"
    var c_start = 2
    var c_end = c_start + cl
    var mono_span = List[Span]()
    var ms = Span.new(0, len(in_mono.as_bytes()))
    ms.mono = True
    mono_span.append(ms^)
    var r2 = List[RoutedEmoji]()
    r2.append(RoutedEmoji(c_start, c_end, EmojiScopeStack.mono()))
    var inline_scope = build_platform_family_scope(in_mono, sans, mono, False, mono_span, no_sf, r2, none_s, empty, empty)
    assert_equal(inline_scope.resolve(Optional[Int](0), c_start), base_mono)
    assert_equal(inline_scope.resolve(Optional[Int](c_start), cl), emoji_mono)
    assert_equal(inline_scope.resolve(Optional[Int](c_end), len(in_mono.as_bytes()) - c_end), base_mono)

    var sun = "\u2600\uFE0F"
    var sl = len(sun.as_bytes())
    var r3 = List[RoutedEmoji]()
    r3.append(RoutedEmoji(0, sl, EmojiScopeStack.base()))
    var pref_scope = build_platform_family_scope(
        sun, sans, mono, False, no_spans, no_sf, r3, Optional[String]("Noto Color Emoji"), empty, empty
    )
    assert_equal(
        pref_scope.resolve(Optional[Int](0), sl), '"Noto Color Emoji", emoji, "InterVariable", system-ui, sans-serif'
    )
    var selected: List[String] = ["Twemoji"]
    var full_scope = build_platform_family_scope(
        sun, sans, mono, False, no_spans, no_sf, r3, Optional[String]('"Noto Color Emoji", "Rune Platform"'), selected, empty
    )
    assert_equal(
        full_scope.resolve(Optional[Int](0), sl),
        '"Noto Color Emoji", "Twemoji", emoji, "InterVariable", system-ui, sans-serif',
    )

    var mixed = "hi \u2600\uFE0F bye"
    var ml = len(mixed.as_bytes())
    var s_start = 3
    var s_end = s_start + sl
    var r4 = List[RoutedEmoji]()
    r4.append(RoutedEmoji(s_start, s_end, EmojiScopeStack.base()))
    var mixed_scope = build_platform_family_scope(mixed, sans, mono, False, no_spans, no_sf, r4, none_s, empty, empty)
    assert_equal(mixed_scope.resolve(Optional[Int](0), s_start), base_sans)
    assert_equal(mixed_scope.resolve(Optional[Int](s_start), sl), emoji_sans)
    assert_equal(mixed_scope.resolve(Optional[Int](s_end), ml - s_end), base_sans)

    var span_stack = stack(
        named("Georgia"), named("SpanColor"), generic(GenericFamily.Serif), named("InterVariable"), named(PLATFORM_FAMILY_NAME)
    )
    var span_selected: List[String] = ["SpanColor"]
    var span_families = List[FamilyRange]()
    span_families.append(FamilyRange(0, ml, span_stack.copy()))
    var r5 = List[RoutedEmoji]()
    r5.append(RoutedEmoji(s_start, s_end, EmojiScopeStack.span(0, False, span_selected)))
    var styled = build_platform_family_scope(mixed, sans, mono, False, no_spans, span_families, r5, none_s, empty, empty)
    var want_span_text = '"Georgia", "SpanColor", serif, "InterVariable", system-ui, sans-serif'
    var want_span_emoji = '"SpanColor", emoji, "Georgia", serif, "InterVariable", system-ui, sans-serif'
    assert_equal(styled.resolve(Optional[Int](0), s_start), want_span_text)
    assert_equal(styled.resolve(Optional[Int](s_start), sl), want_span_emoji)
    assert_equal(styled.resolve(Optional[Int](s_end), ml - s_end), want_span_text)

    var bare_mono = stack(named("OpenMono"), named(PLATFORM_FAMILY_NAME))
    var bare_sf = List[FamilyRange]()
    bare_sf.append(FamilyRange(0, cl, bare_mono.copy()))
    var r6 = List[RoutedEmoji]()
    r6.append(RoutedEmoji(0, cl, EmojiScopeStack.span(0, True, empty)))
    var bare_scope = build_platform_family_scope(cross, sans, mono, False, no_spans, bare_sf, r6, none_s, empty, empty)
    assert_equal(bare_scope.resolve(Optional[Int](0), cl), emoji_mono)

    var adj = "\u2600\uFE0F\u274C"
    var mid = sl
    var al = len(adj.as_bytes())
    var adj_mono_span = List[Span]()
    var ams = Span.new(mid, al)
    ams.mono = True
    adj_mono_span.append(ams^)
    var r7 = List[RoutedEmoji]()
    r7.append(RoutedEmoji(0, mid, EmojiScopeStack.base()))
    r7.append(RoutedEmoji(mid, al, EmojiScopeStack.mono()))
    var adj_mono_scope = build_platform_family_scope(adj, sans, mono, False, adj_mono_span, no_sf, r7, none_s, empty, empty)
    assert_equal(adj_mono_scope.resolve(Optional[Int](0), mid), emoji_sans)
    assert_equal(adj_mono_scope.resolve(Optional[Int](mid), al - mid), emoji_mono)

    var adj_sf = List[FamilyRange]()
    adj_sf.append(FamilyRange(mid, al, span_stack.copy()))
    var r8 = List[RoutedEmoji]()
    r8.append(RoutedEmoji(0, mid, EmojiScopeStack.base()))
    r8.append(RoutedEmoji(mid, al, EmojiScopeStack.span(0, False, span_selected)))
    var adj_span_scope = build_platform_family_scope(adj, sans, mono, False, no_spans, adj_sf, r8, none_s, empty, empty)
    assert_equal(adj_span_scope.resolve(Optional[Int](0), mid), emoji_sans)
    assert_equal(adj_span_scope.resolve(Optional[Int](mid), al - mid), want_span_emoji)


def test_platform_family_scope_splits_graphemes_only_when_resolved_css_changes() raises:
    var text = "a \u2600\uFE0F\u274C\u274C z"
    var sun_start = 2
    var cross1_start = sun_start + 6
    var cross2_start = cross1_start + 3
    var emoji_end = cross2_start + 3
    var run_len = emoji_end - sun_start
    var graphemes: List[UInt32] = [0, UInt32(cross1_start - sun_start), UInt32(cross2_start - sun_start)]
    var tl = len(text.as_bytes())

    var plain = PlatformFamilyScope(tl, "base", List[Int](), List[Int](), List[String]())
    assert_false(Bool(plain.split_grapheme_families(Optional[Int](sun_start), run_len, graphemes)))

    var same_css = PlatformFamilyScope(tl, "emoji-a", [cross1_start], [emoji_end], ["emoji-a"])
    assert_false(Bool(same_css.split_grapheme_families(Optional[Int](sun_start), run_len, graphemes)))

    var split = PlatformFamilyScope(
        tl, "base", [sun_start, cross1_start], [cross1_start, emoji_end], ["emoji-sans", "emoji-mono"]
    )
    var got_o = split.split_grapheme_families(Optional[Int](sun_start), run_len, graphemes)
    var got = got_o.take()
    assert_equal(len(got), 2)
    assert_equal(got[0][0], 0)
    assert_equal(got[0][1], 1)
    assert_equal(got[0][2], "emoji-sans")
    assert_equal(got[1][0], 1)
    assert_equal(got[1][1], 3)
    assert_equal(got[1][2], "emoji-mono")

    var mid_fe0f = sun_start + 3
    var mid_split = PlatformFamilyScope(tl, "emoji-sans", [mid_fe0f], [emoji_end], ["emoji-mono"])
    var got2_o = mid_split.split_grapheme_families(Optional[Int](sun_start), run_len, graphemes)
    var got2 = got2_o.take()
    assert_equal(len(got2), 2)
    assert_equal(got2[0][2], "emoji-sans")
    assert_equal(got2[1][2], "emoji-mono")
    assert_equal(got2[1][0], 1)
    assert_equal(got2[1][1], 3)

    var one: List[UInt32] = [0]
    assert_false(Bool(split.split_grapheme_families(Optional[Int](sun_start), cross1_start - sun_start, one)))
    assert_false(Bool(split.split_grapheme_families(None, run_len, graphemes)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
