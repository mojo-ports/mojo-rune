# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/on_demand/matching.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.tok import TextStyle
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import Span
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fallback import Route, RouteRange
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_lazy_pua import FamilyRange, Range
from rune_text_fonts.fonts_scripts import emoji_family_list
from rune_text_fonts.fonts_util import decode_at, is_char_boundary
from rune_text_fonts.fonts_on_demand import (
    FETCH_IDLE,
    LazyFont,
    OnDemandState,
    StyleCursor,
    UncoveredList,
    collect_matching_urls,
    collect_style_spans,
    family_covers_char,
    push_boundary_cuts,
    ref_span_style,
    rfind_family,
    sort_dedup,
    has_emoji_route,
    stack_mentions_family,
)


def ref_collect_urls(
    mut state: OnDemandState,
    aliases: FamilyAliases,
    fonts: FontCollection,
    uncovered: List[Range],
    text: String,
    style: TextStyle,
    spans: List[Span],
    sans: List[FontFamilyName],
    mono: List[FontFamilyName],
    span_families: List[FamilyRange],
    script_families: List[FamilyRange],
    routes: List[RouteRange],
    preferred_emoji: Optional[String],
) -> List[String]:
    """URLs of idle rules a shaped `text` references (family rules by stack, weight, italic and
    uncovered Unicode ranges; fallback rules by uncovered code points), marked `Loading`."""
    var urls = List[String]()
    var tb = text.as_bytes()
    var n = len(tb)
    if n == 0 or not state.has_idle():
        return urls^
    if state.has_idle_family_rules():
        var emoji_families = List[FontFamilyName]()
        if preferred_emoji:
            var any_emoji = False
            for r in routes:
                if r.route == Route.Emoji:
                    any_emoji = True
                    break
            if any_emoji:
                emoji_families = emoji_family_list(preferred_emoji.value())
        var has_emoji = len(emoji_families) != 0
        var cuts = List[Int]()
        cuts.append(0)
        cuts.append(n)
        for s in spans:
            if s.start < s.end and (s.mono or s.weight.__bool__() or s.italic):
                push_boundary_cuts(text, Int(s.start), Int(s.end), cuts)
        for r in span_families:
            push_boundary_cuts(text, r.start, r.end, cuts)
        for r in script_families:
            push_boundary_cuts(text, r.start, r.end, cuts)
        if has_emoji:
            for r in routes:
                if r.route == Route.Emoji:
                    push_boundary_cuts(text, r.start, r.end, cuts)
        sort_dedup(cuts)
        for w in range(len(cuts) - 1):
            var a = cuts[w]
            var b = cuts[w + 1]
            if a >= b or not state.has_idle_family_rules():
                continue
            var st = ref_span_style(style, spans, a)
            var weight = st[0]
            var italic = st[1]
            var is_mono = st[2]
            var sf = rfind_family(span_families, a)
            var active_stack: List[FontFamilyName]
            if sf >= 0:
                active_stack = span_families[sf].stack.copy()
            elif len(mono) != 0 and is_mono:
                active_stack = mono.copy()
            else:
                active_stack = sans.copy()
            var scf = rfind_family(script_families, a)
            var seg_has_emoji = has_emoji and has_emoji_route(routes, a, b)
            var seg = String(unsafe_from_utf8=tb[a:b])
            for i in range(len(state.rules)):
                var url_idx = state.rules[i].url_idx
                if state.urls[url_idx].status != FETCH_IDLE:
                    continue
                if not state.rules[i].family:
                    continue
                var target = state.rules[i].family.value()
                if not state.rules[i].matches_weight(weight) or not state.rules[i].matches_italic(italic):
                    continue
                var mentioned = stack_mentions_family(active_stack, target)
                if not mentioned and scf >= 0:
                    mentioned = stack_mentions_family(script_families[scf].stack, target)
                if not mentioned and seg_has_emoji:
                    mentioned = stack_mentions_family(emoji_families, target)
                if not mentioned:
                    continue
                var matched = len(state.rules[i].unicode_ranges) == 0
                if not matched:
                    var sb = seg.as_bytes()
                    var k = 0
                    while k < len(sb):
                        var d = decode_at(sb, k)
                        k += d[1]
                        if state.rules[i].matches_char(d[0]) and not family_covers_char(aliases, fonts, target, d[0], weight, italic):
                            matched = True
                            break
                if matched:
                    var url = state.mark_loading(url_idx)
                    if url:
                        urls.append(url.take())
    if state.has_idle_fallback_rules():
        for ur in uncovered:
            var start = min(ur.start, n)
            var end = min(ur.end, n)
            if start < end and is_char_boundary(text, start) and is_char_boundary(text, end):
                var k = start
                while k < end:
                    var d = decode_at(tb, k)
                    var st = ref_span_style(style, spans, k)
                    for i in range(len(state.rules)):
                        var url_idx = state.rules[i].url_idx
                        if state.urls[url_idx].status != FETCH_IDLE or state.rules[i].family:
                            continue
                        if (
                            state.rules[i].matches_weight(st[0])
                            and state.rules[i].matches_italic(st[1])
                            and state.rules[i].matches_char(d[0])
                        ):
                            var url = state.mark_loading(url_idx)
                            if url:
                                urls.append(url.take())
                    k += d[1]
                    if not state.has_idle_fallback_rules():
                        return urls^
    return urls^


def named(n: String) -> FontFamilyName:
    return FontFamilyName.named(n)


def stack1(n: String) -> List[FontFamilyName]:
    var l = List[FontFamilyName]()
    l.append(named(n))
    return l^


def build_state(fonts: List[LazyFont]) raises -> OnDemandState:
    var state = OnDemandState()
    for f in fonts:
        assert_true(state.register(f))
    return state^


def lf(*xs: LazyFont) -> List[LazyFont]:
    var l = List[LazyFont]()
    for x in xs:
        l.append(x.copy())
    return l^


def rng(lo: Int, hi: Int) -> List[Tuple[UInt32, UInt32]]:
    return [(UInt32(lo), UInt32(hi))]


def same(a: Tuple[Float32, Bool, Bool], b: Tuple[Float32, Bool, Bool]) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2]


def sp(start: Int, end: Int) -> Span:
    return Span.new(start, end)


def test_style_sweep_matches_brute_force_across_orders_and_edges() raises:
    var text_len = 12
    var spans = List[Span]()
    var s = sp(6, 10)
    s.weight = Optional[Float32](700.0)
    spans.append(s^)
    s = sp(2, 8)
    s.weight = Optional[Float32](300.0)
    spans.append(s^)
    s = sp(2, 8)
    s.italic = True
    spans.append(s^)
    s = sp(0, 4)
    s.mono = True
    spans.append(s^)
    s = sp(4, 4)
    s.weight = Optional[Float32](900.0)
    s.italic = True
    s.mono = True
    spans.append(s^)
    s = sp(9, 3)
    s.weight = Optional[Float32](900.0)
    s.italic = True
    s.mono = True
    spans.append(s^)
    s = sp(0, 12)
    s.size = Optional[Float32](20.0)
    spans.append(s^)
    s = sp(2, 5)
    s.weight = Optional[Float32](550.0)
    spans.append(s^)
    s = sp(10, 20)
    s.weight = Optional[Float32](800.0)
    spans.append(s^)
    s = sp(15, 18)
    s.weight = Optional[Float32](100.0)
    spans.append(s^)
    var style = TextStyle(16.0, 400.0)
    var sorted = collect_style_spans(spans, text_len)
    var cursor = StyleCursor()
    for at in range(text_len):
        assert_true(same(cursor.resolve(sorted, style, at), ref_span_style(style, spans, at)))
    for k in range(text_len):
        var at = text_len - 1 - k
        assert_true(same(cursor.resolve(sorted, style, at), ref_span_style(style, spans, at)))
    var order: List[Int] = [11, 0, 5, 2, 7, 1, 9, 4, 4, 10, 3, 8, 6]
    for at in order:
        assert_true(same(cursor.resolve(sorted, style, at), ref_span_style(style, spans, at)))

    var base_italic = style.copy()
    base_italic.italic = True
    cursor.reset()
    var empty = collect_style_spans(List[Span](), text_len)
    assert_equal(len(empty), 0)
    assert_true(same(cursor.resolve(empty, base_italic, 0), (Float32(400.0), True, False)))
    assert_true(same(cursor.resolve(sorted, base_italic, 0), ref_span_style(base_italic, spans, 0)))


def test_ascii_early_exit_skips_non_ascii_idle_rules_and_matches_empty_or_ascii_ranges() raises:
    var aliases = FamilyAliases()
    var fonts = FontCollection()
    var sans = stack1("Brand")
    var none_f = List[FontFamilyName]()
    var no_fams = List[FamilyRange]()
    var no_spans = List[Span]()
    var no_routes = List[RouteRange]()
    var style = TextStyle(16.0, 400.0)

    var non_ascii = build_state(
        lf(
            LazyFont.for_family("Brand", "greek.woff2").with_unicode_ranges(rng(0x0370, 0x03FF)),
            LazyFont.for_ranges("cjk.woff2", rng(0x4E00, 0x9FFF)),
            LazyFont.for_ranges("latin1.woff2", rng(0x0080, 0x00FF)),
        )
    )
    assert_false(non_ascii.register(LazyFont.for_ranges("inverted.woff2", rng(0x0080, 0x0040))))
    var layout = UncoveredList([Range(0, 5)])
    var got = collect_matching_urls(
        non_ascii, aliases, fonts, layout, "Hello", style, no_spans, sans, none_f, no_fams, no_fams, no_routes, None
    )
    assert_equal(len(got), 0)
    assert_equal(layout.calls, 0)

    # Empty `unicode_ranges` and inverted family ranges (normalized to empty) match ASCII.
    var unranged = build_state(
        lf(
            LazyFont.for_family("Brand", "brand.woff2"),
            LazyFont.for_family("Brand", "brand-inv.woff2").with_unicode_ranges(rng(0x0080, 0x0040)),
        )
    )
    var got_unranged = collect_matching_urls(
        unranged, aliases, fonts, layout, "Hi", style, no_spans, sans, none_f, no_fams, no_fams, no_routes, None
    )
    assert_true(got_unranged == List[String](["brand.woff2", "brand-inv.woff2"]))

    # Inclusive 0x00..=0x7F boundary (`0x7F` DEL) matches ASCII fallback.
    var del_state = build_state(lf(LazyFont.for_ranges("del.woff2", rng(0x007F, 0x007F))))
    var del_layout = UncoveredList([Range(0, 1)])
    var got_del = collect_matching_urls(
        del_state, aliases, fonts, del_layout, "\x7f", style, no_spans, none_f, none_f, no_fams, no_fams, no_routes, None
    )
    assert_true(got_del == List[String](["del.woff2"]))
    assert_equal(del_layout.calls, 1)

    # Shared URL claimed by family rule clears `idle.fallback` before uncovered traversal.
    var shared = build_state(
        lf(LazyFont.for_family("Brand", "shared.woff2"), LazyFont.for_ranges("shared.woff2", rng(0x0041, 0x005A)))
    )
    var shared_layout = UncoveredList([Range(0, 1)])
    var got_shared = collect_matching_urls(
        shared, aliases, fonts, shared_layout, "A", style, no_spans, sans, none_f, no_fams, no_fams, no_routes, None
    )
    assert_true(got_shared == List[String](["shared.woff2"]))
    assert_equal(shared_layout.calls, 0)
    var shared_idle = shared.idle_summary(False)
    assert_true(not shared_idle.family and not shared_idle.family_ranged and not shared_idle.fallback)

    # Mixed non-ASCII family + ASCII fallback reports only fallback for ASCII queries.
    var mixed = build_state(
        lf(
            LazyFont.for_family("Brand", "m-greek.woff2").with_unicode_ranges(rng(0x0370, 0x03FF)),
            LazyFont.for_ranges("m-ascii.woff2", rng(0x0041, 0x005A)),
        )
    )
    var mixed_ascii = mixed.idle_summary(True)
    assert_true(not mixed_ascii.family and not mixed_ascii.family_ranged and mixed_ascii.fallback)
    var mixed_all = mixed.idle_summary(False)
    assert_true(mixed_all.family and mixed_all.family_ranged and mixed_all.fallback)
    mixed.mark_failed("m-ascii.woff2")
    var after_fail = mixed.idle_summary(True)
    assert_true(not after_fail.family and not after_fail.fallback)


def test_collect_matching_urls_matches_reference_for_overlaps_bidi_and_generic_slices() raises:
    var aliases = FamilyAliases()
    var fonts = FontCollection()
    var rules = lf(
        LazyFont.for_family("Brand", "greek.woff2").with_unicode_ranges(rng(0x0370, 0x03FF)),
        LazyFont.for_family("Brand", "latin.woff2").with_unicode_ranges(rng(0x0041, 0x005A)),
        LazyFont.for_family("MonoFace", "mono-bold-it.woff2").with_weight(700.0).with_italic(True),
        LazyFont.for_family("SpanFace", "span-300.woff2").with_weight(300.0),
        LazyFont.for_family("ScriptFace", "script.woff2"),
        LazyFont.for_family("EmojiFace", "emoji.woff2"),
        LazyFont.for_ranges("fb-bold.woff2", rng(0x4E00, 0x9FFF)).with_weight(700.0),
        LazyFont.for_ranges("fb-reg.woff2", rng(0x0600, 0x06FF)).with_weight(400.0),
    )
    # "A" (0..1), "Ω" (1..3), "世" (3..6), "م" (6..8), "x" (8..9), "y" (9..10)
    var text = "AΩ世مxy"
    var spans = List[Span]()
    var s = sp(0, 1)
    s.weight = Optional[Float32](400.0)
    spans.append(s^)
    s = sp(3, 6)
    s.weight = Optional[Float32](700.0)
    spans.append(s^)
    s = sp(8, 10)
    s.mono = True
    s.weight = Optional[Float32](500.0)
    spans.append(s^)
    s = sp(8, 9)
    s.weight = Optional[Float32](700.0)
    s.italic = True
    spans.append(s^)
    s = sp(9, 10)
    s.weight = Optional[Float32](300.0)
    spans.append(s^)
    s = sp(1, 2)
    s.weight = Optional[Float32](900.0)
    spans.append(s^)
    s = sp(5, 5)
    s.weight = Optional[Float32](900.0)
    s.mono = True
    spans.append(s^)
    var sans = stack1("Brand")
    var mono = stack1("MonoFace")
    var span_fams = List[FamilyRange]()
    span_fams.append(FamilyRange(9, 10, stack1("SpanFace")))
    var script_fams = List[FamilyRange]()
    script_fams.append(FamilyRange(3, 6, stack1("ScriptFace")))
    var routes = List[RouteRange]()
    routes.append(RouteRange(6, 8, Route.Emoji))
    # Descending visual order simulates RTL/bidi uncovered ranges.
    var uncovered = List[Range]()
    uncovered.append(Range(6, 8))
    uncovered.append(Range(3, 6))
    var style = TextStyle(16.0, 400.0)

    var fast_state = build_state(rules)
    var ref_state = build_state(rules)
    var layout = UncoveredList(uncovered)
    var got = collect_matching_urls(
        fast_state, aliases, fonts, layout, text, style, spans, sans, mono, span_fams, script_fams, routes,
        Optional[String]("EmojiFace"),
    )
    var expected = ref_collect_urls(
        ref_state, aliases, fonts, uncovered, text, style, spans, sans, mono, span_fams, script_fams, routes,
        Optional[String]("EmojiFace"),
    )
    assert_true(got == expected)
    assert_true(len(got) > 0)
    # Exact push order: "latin.woff2" matches on cut 0..1 before "greek.woff2" on 1..3.
    var latin_pos = -1
    var greek_pos = -1
    for i in range(len(got)):
        if got[i] == "latin.woff2":
            latin_pos = i
        if got[i] == "greek.woff2":
            greek_pos = i
    assert_true(latin_pos >= 0 and greek_pos >= 0 and latin_pos < greek_pos)


def test_unranged_identical_adjacent_cuts_skip_redundantly_and_empty_text_returns_early() raises:
    var aliases = FamilyAliases()
    var fonts = FontCollection()
    var style = TextStyle(16.0, 400.0)
    var none_f = List[FontFamilyName]()
    var no_fams = List[FamilyRange]()
    var no_routes = List[RouteRange]()
    var state = build_state(lf(LazyFont.for_family("Brand", "brand.woff2"), LazyFont.for_family("Other", "other.woff2")))
    var layout = UncoveredList([Range(0, 4)])
    var spans = List[Span]()
    var s = sp(0, 2)
    s.weight = Optional[Float32](400.0)
    spans.append(s^)
    s = sp(2, 4)
    s.weight = Optional[Float32](400.0)
    spans.append(s^)
    var sans = stack1("Brand")
    var got = collect_matching_urls(
        state, aliases, fonts, layout, "abcd", style, spans, sans, none_f, no_fams, no_fams, no_routes, None
    )
    assert_true(got == List[String](["brand.woff2"]))
    assert_equal(state.status_of("other.woff2").value(), FETCH_IDLE)
    assert_equal(layout.calls, 0)
    var empty_got = collect_matching_urls(
        state, aliases, fonts, layout, "", style, spans, sans, none_f, no_fams, no_fams, no_routes, None
    )
    assert_equal(len(empty_got), 0)
    assert_equal(layout.calls, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
