# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/full_faces/inter_demand.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run from the repository root (reads `upstream/src/scripts/web-fonts.sh`)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.tok import Family, TextStyle
from rune_text_types.tt_span import Span, SpanStyle
from rune_text_fonts.fonts_inter_demand import (
    embedded_inter_first_ranges,
    EmbeddedInterDemand,
    css_list_names_inter,
    explicit_family_names_inter,
    is_embedded_inter_first_char,
    layout_demands_embedded_inter,
    run_needs_full_inter,
)
from rune_text_fonts.fonts_loaded_files import ShapedRuns, VisibleRun
from rune_text_fonts.golden.golden_collection import read_file
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_state import FontState


def hex_val(s: String) raises -> UInt32:
    var v = UInt32(0)
    for c in s.codepoints():
        var d = Int(c)
        if d >= 48 and d <= 57:
            v = v * 16 + UInt32(d - 48)
        elif d >= 97 and d <= 102:
            v = v * 16 + UInt32(d - 97 + 10)
        elif d >= 65 and d <= 70:
            v = v * 16 + UInt32(d - 65 + 10)
        else:
            raise Error("bad hex")
    return v


def test_embedded_inter_first_ranges_match_web_fonts_script() raises:
    var raw = read_file("upstream/src/scripts/web-fonts.sh")
    var contents = String(unsafe_from_utf8=raw)
    var spec = String("")
    var found = False
    for line in contents.split("\n"):
        var t = String(line.strip())
        if t.startswith("first="):
            spec = String(t[byte=6:]).replace("'", "").replace('"', "")
            found = True
            break
    assert_true(found)
    var parsed = List[Tuple[UInt32, UInt32]]()
    for tok in spec.split(","):
        var t = String(tok.strip())
        assert_true(t.startswith("U+"))
        var hex = String(t[byte=2:])
        var parts = hex.split("-")
        if len(parts) == 2:
            parsed.append((hex_val(String(parts[0])), hex_val(String(parts[1]))))
        else:
            var cp = hex_val(hex)
            parsed.append((cp, cp))
    var expected = embedded_inter_first_ranges()
    assert_equal(len(parsed), len(expected))
    for i in range(len(parsed)):
        assert_equal(parsed[i][0], expected[i][0])
        assert_equal(parsed[i][1], expected[i][1])


def test_run_needs_full_inter_covers_first_subset_and_rejects_outside_chars() raises:
    var covered = "Hello\n\r\tcafé Ω Привет € → ⌘ " + chr(0xFFFD)
    var cn = len(covered.as_bytes())
    assert_false(run_needs_full_inter(covered, 0, cn))
    assert_false(run_needs_full_inter(covered, 0, 0))
    assert_false(run_needs_full_inter(covered, -1, 0))  # usize::MAX..0
    assert_false(run_needs_full_inter("abc", 0, 0))
    assert_true(run_needs_full_inter("é", 1, 1))  # not a char boundary
    assert_true(run_needs_full_inter("abc", 99, 99))
    assert_true(run_needs_full_inter("abc", 0, 99))
    assert_true(run_needs_full_inter("a\x0bb", 0, 3))
    assert_true(run_needs_full_inter("a\x0cb", 0, 3))
    assert_false(is_embedded_inter_first_char(0x0B))
    assert_false(is_embedded_inter_first_char(0x0C))
    assert_false(is_embedded_inter_first_char(0x1EBF))
    assert_false(is_embedded_inter_first_char(0x1F00))
    assert_false(is_embedded_inter_first_char(0x0301))
    var e_acute = "e" + chr(0x0301)
    assert_true(run_needs_full_inter(e_acute, 0, len(e_acute.as_bytes())))
    var tieng = "Ti" + chr(0x1EBF) + "ng"
    assert_true(run_needs_full_inter(tieng, 0, len(tieng.as_bytes())))


def test_demand_latch_runs_the_hook_once_and_late_hooks_run_immediately() raises:
    var d = EmbeddedInterDemand()
    assert_false(d.is_requested())
    assert_true(d.request())
    assert_false(d.request())
    assert_equal(d.hook_calls, 0)
    d.set_fetcher()  # demand already latched: invoked immediately
    assert_equal(d.hook_calls, 1)
    var e = EmbeddedInterDemand()
    e.set_fetcher()
    assert_equal(e.hook_calls, 0)
    assert_true(e.request())
    assert_false(e.request())
    assert_equal(e.hook_calls, 1)


def test_layout_demands_full_inter_for_outside_chars_and_explicit_inter_fallthrough() raises:
    var families = (String("Inter"), String("IBM Plex Mono"))
    var style = TextStyle(16.0, 400.0)
    var no_spans = List[Span]()
    var layout = ShapedRuns()
    layout.visible.append(VisibleRun(0, 5, 16.0, 7, 0))
    var ids: List[UInt64] = [7]
    assert_true(css_list_names_inter("  inter "))
    assert_true(css_list_names_inter('"Foo", Inter'))
    assert_false(css_list_names_inter("Foo, sans-serif"))
    # A run drawn by the cut-Inter face with only subset characters does not demand the full face.
    assert_false(
        layout_demands_embedded_inter(layout, ids, families, False, True, "Hello", style, no_spans, List[SpanStyle]())
    )
    # A run on another blob while the sans slot names "Inter" does.
    var other = ShapedRuns()
    other.visible.append(VisibleRun(0, 5, 16.0, 9, 0))
    assert_true(
        layout_demands_embedded_inter(other, ids, families, False, True, "Hello", style, no_spans, List[SpanStyle]())
    )
    var plain = (String("Geist"), String("IBM Plex Mono"))
    assert_false(
        layout_demands_embedded_inter(other, ids, plain, False, True, "Hello", style, no_spans, List[SpanStyle]())
    )
    # A run covered by cut-Inter containing a character outside the subset demands the full face.
    var cjk = ShapedRuns()
    cjk.visible.append(VisibleRun(0, 3, 16.0, 7, 0))
    assert_true(
        layout_demands_embedded_inter(cjk, ids, plain, False, True, "\u4e2d", style, no_spans, List[SpanStyle]())
    )
    assert_true(explicit_family_names_inter(families, False, True, 0, style, no_spans, List[SpanStyle]()))


def test_state_check_latches_only_when_the_state_has_cut_inter_and_a_latch() raises:
    var g = FontGlobals("upstream/src/crates/rune-text-fonts/assets/")
    var regular = g.inter.embedded_inter_blob(0, g.ids)
    var layout = ShapedRuns()
    layout.visible.append(VisibleRun(0, 3, 16.0, regular.id(), 0))
    var no_spans = List[Span]()
    var no_styles = List[SpanStyle]()
    var style = TextStyle(14.0, 400.0)
    var st = FontState()
    st.isolated = True
    # The character U+4E2D is outside the `web/first` subset: demand once both preconditions hold.
    var text = String("a") + chr(0x4E2D)
    st.check_embedded_inter_demand(g, layout, text, style, no_spans, no_styles)
    assert_false(Bool(st.local_embedded_inter))  # no latch installed: nothing happens
    st.local_embedded_inter = Optional[EmbeddedInterDemand](EmbeddedInterDemand())
    st.check_embedded_inter_demand(g, layout, text, style, no_spans, no_styles)
    assert_false(st.local_embedded_inter.value().is_requested())  # state has no cut Inter faces
    st.has_embedded_inter = True
    st.check_embedded_inter_demand(g, layout, "ascii", style, no_spans, no_styles)
    assert_false(st.local_embedded_inter.value().is_requested())  # inside the subset
    st.check_embedded_inter_demand(g, layout, text, style, no_spans, no_styles)
    assert_true(st.local_embedded_inter.value().is_requested())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
