# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/families.rs, family_features.rs, lazy_pua.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of the layout-reading `FontState` hooks (`family_feature_overrides`, `lazy_pua_families_for`,
`layout_resolved_family`, `chosen_for_window` / `chosen_for_child_surface`). Upstream has no unit test
for these (they are exercised through `rune-text`); these check each documented behaviour. Run from
the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_span import SpanFamily, SpanStyle
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_layout_hooks import (
    chosen_for_child_surface,
    chosen_for_window,
    family_feature_overrides,
    flat_style_at,
    layout_resolved_family,
    lazy_pua_families_for,
    mono_cuts_in,
)
from rune_text_fonts.fonts_lazy_pua import LazyPuaState, Range, StaticFont, step_materialized, step_pua_observed, step_register
from rune_text_fonts.fonts_loaded_files import ShapedRuns, VisibleRun
from rune_text_fonts.fonts_measure_scope import MeasureScope
from rune_text_fonts.fonts_state import FontState
from rune_text_fonts.golden.golden_collection import read_file

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def ss01() -> Feature:
    return Feature(ByteTag(115, 115, 48, 49), 1)


def inter_state(mut g: FontGlobals) raises -> FontState:
    var st = FontState()
    st.isolated = True
    st.system_fonts = Optional[Bool](False)
    _ = g.inter.register_bundled_fonts(st.fonts, g.declared, g.ids)
    return st^


def inter_blob(st: FontState) -> UInt64:
    return st.fonts.families[0].faces[0].blob_id


def test_mono_cuts_match_span_map_for_each_in() raises:
    var spans = List[Range]()
    spans.append(Range(2, 4))
    spans.append(Range(6, 8))
    var cuts = mono_cuts_in(spans, Range(0, 10))
    var want = [Range(0, 2), Range(2, 4), Range(4, 6), Range(6, 8), Range(8, 10)]
    assert_equal(len(cuts), len(want))
    for i in range(len(want)):
        assert_true(cuts[i] == want[i])
    assert_equal(len(mono_cuts_in(spans, Range(3, 3))), 0)
    var inside = mono_cuts_in(spans, Range(3, 7))
    assert_equal(len(inside), 3)
    assert_true(inside[0] == Range(3, 4) and inside[1] == Range(4, 6) and inside[2] == Range(6, 7))
    var none = mono_cuts_in(List[Range](), Range(1, 5))
    assert_equal(len(none), 1)
    assert_true(none[0] == Range(1, 5))


def test_flat_style_at_finds_the_covering_style() raises:
    var styles = List[SpanStyle]()
    styles.append(SpanStyle(0, 3))
    styles.append(SpanStyle(5, 9))
    assert_equal(flat_style_at(styles, 0), 0)
    assert_equal(flat_style_at(styles, 2), 0)
    assert_equal(flat_style_at(styles, 3), -1)
    assert_equal(flat_style_at(styles, 4), -1)
    assert_equal(flat_style_at(styles, 5), 1)
    assert_equal(flat_style_at(styles, 9), -1)


def test_family_feature_overrides_emit_only_where_the_resolved_family_differs() raises:
    var g = FontGlobals(ASSETS)
    var st = inter_state(g)
    var layout = ShapedRuns()
    layout.visible.append(VisibleRun(0, 5, 16.0, inter_blob(st), 0))
    var none_spans = List[Range]()
    var no_styles = List[SpanStyle]()
    var base = List[Feature]()
    var text = "Hello"

    # No per-family defaults registered: nothing to override.
    var empty = family_feature_overrides(
        st, layout, text, False, none_spans, no_styles, base, None, List[Range](), None
    )
    assert_equal(len(empty), 0)

    assert_true(st.set_family_features("Inter", "'ss01' 1"))
    # Pass 1 predicted no defaults but the run resolved to Inter: one override over the run.
    var o = family_feature_overrides(st, layout, text, False, none_spans, no_styles, base, None, List[Range](), None)
    assert_equal(len(o), 1)
    assert_true(o[0].range == Range(0, 5))
    assert_false(o[0].is_mono)
    assert_equal(len(o[0].features), 1)
    assert_true(o[0].features[0].tag == ss01().tag and o[0].features[0].value == 1)

    # Pass 1 already predicted Inter's defaults: nothing differs.
    var pred = Optional[List[Feature]]([ss01()])
    var same = family_feature_overrides(st, layout, text, False, none_spans, no_styles, base, None, List[Range](), pred)
    assert_equal(len(same), 0)

    # A monospace element merges the ligature switch-off.
    var mono = family_feature_overrides(st, layout, text, True, none_spans, no_styles, base, None, List[Range](), None)
    assert_equal(len(mono), 1)
    assert_true(mono[0].is_mono)
    assert_true(len(mono[0].features) > 1)

    # Spans: a mono span over 1..3 cuts the run into three ranges; the mono middle differs from the
    # ends in `is_mono`, and equal neighbours coalesce.
    var mono_spans = List[Range]()
    mono_spans.append(Range(1, 3))
    var cut = family_feature_overrides(st, layout, text, False, mono_spans, no_styles, base, None, List[Range](), None)
    assert_equal(len(cut), 3)
    assert_true(cut[0].range == Range(0, 1) and cut[1].range == Range(1, 3) and cut[2].range == Range(3, 5))
    assert_true((not cut[0].is_mono) and cut[1].is_mono and (not cut[2].is_mono))

    # A flat style with an explicit mono family over 2..4.
    var styles = List[SpanStyle]()
    styles.append(SpanStyle(2, 4).family(SpanFamily.Mono()))
    var flat = family_feature_overrides(st, layout, text, False, none_spans, styles, base, None, List[Range](), None)
    assert_equal(len(flat), 3)
    assert_true(flat[1].range == Range(2, 4) and flat[1].is_mono)

    # A pre-resolved range (explicit span features) is excluded from the Pass 1 defaults: with the
    # prediction equal to the actual defaults, only the resolved range reports an override.
    var resolved = List[Range]()
    resolved.append(Range(1, 2))
    var res = family_feature_overrides(st, layout, text, False, mono_spans, no_styles, base, None, resolved, pred)
    assert_true(len(res) >= 1)
    assert_true(res[0].range.start <= 1)


def test_lazy_pua_families_for_scans_text_only_when_families_are_active() raises:
    var g = FontGlobals(ASSETS)
    var st = inter_state(g)
    var pua = String("a") + chr(0xE000) + "b"
    # No lazy PUA state: nothing to report.
    var none = lazy_pua_families_for(st, g, pua)
    assert_equal(len(none[0]), 0)
    assert_equal(len(none[1]), 0)

    var state = LazyPuaState()
    _ = step_register(state, [StaticFont(1, read_file(ASSETS + "IBMPlexMono-Regular.ttf"))])
    _ = step_pua_observed(state)
    _ = step_materialized(state, ["Icons"])
    st.local_lazy_pua = Optional[LazyPuaState](state^)
    var got = lazy_pua_families_for(st, g, pua)
    assert_equal(len(got[0]), 1)
    assert_true(got[0][0] == Range(1, 4))
    assert_true(got[1] == ["Icons"])
    # ASCII text and text without PUA code points return nothing.
    assert_equal(len(lazy_pua_families_for(st, g, "plain")[0]), 0)
    assert_equal(len(lazy_pua_families_for(st, g, "caf" + chr(0xE9))[0]), 0)


def test_layout_resolved_family_reads_the_first_visible_run() raises:
    var g = FontGlobals(ASSETS)
    var st = inter_state(g)
    var layout = ShapedRuns()
    assert_false(Bool(layout_resolved_family(layout, st.fonts)))
    layout.visible.append(VisibleRun(0, 1, 16.0, UInt64(12345), 0))  # not in the collection: skipped
    layout.visible.append(VisibleRun(1, 3, 16.0, inter_blob(st), 0))
    assert_equal(layout_resolved_family(layout, st.fonts).value(), "Inter")


def test_chosen_for_window_and_child_surface_follow_the_chosen_state() raises:
    var g = FontGlobals(ASSETS)
    var scope = MeasureScope()
    var fonts = List[List[UInt8]]()
    # Nothing chosen: the given families come back and are noted in the scope.
    var w0 = chosen_for_window(g, scope, fonts, (String("Inter"), String("IBM Plex Mono")))
    assert_equal(w0.families[0], "Inter")
    assert_equal(w0.families[1], "IBM Plex Mono")
    assert_false(Bool(w0.emoji))
    var epoch0 = w0.epoch

    g.choose_families("Geist", "Geist Mono")
    g.choose_emoji_family(Optional[String]("Noto Color Emoji"))
    var w1 = chosen_for_window(g, scope, fonts, (String("Inter"), String("IBM Plex Mono")))
    assert_equal(w1.families[0], "Geist")
    assert_equal(w1.families[1], "Geist Mono")
    assert_equal(w1.emoji.value(), "Noto Color Emoji")
    assert_true(w1.epoch > epoch0)

    var snap = scope.active_fonts_snapshot()
    assert_equal(snap.families[0], "Geist")
    var c = chosen_for_child_surface(g, scope)
    assert_equal(c.families[0], "Geist")
    assert_equal(c.emoji.value(), "Noto Color Emoji")
    assert_equal(c.epoch, w1.epoch)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
