# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: generic_families_include_ui_variants, monospace_prefers_fixed_pitch_face_and_falls_back_otherwise,
# add_static_font_bytes (its rejection and face-selection parts; the pointer-identity check needs a
# 'static borrow, which Mojo does not have). Not ported: variable_font_wght_normalizes_and_renders_bolder_weight,
# which needs normalized_weight_coords, shape_run_to_path and the render path.
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from rune_svg.text.mod import FontSet, is_generic_family

comptime INTER_PATH: String = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"
comptime MONO_PATH: String = "upstream/src/crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf"


def test_generic_families_include_ui_variants() raises:
    var families = List[String]()
    families.append("serif")
    families.append("sans-serif")
    families.append("monospace")
    families.append("cursive")
    families.append("fantasy")
    families.append("system-ui")
    families.append("ui-sans-serif")
    families.append("ui-serif")
    families.append("ui-monospace")
    families.append("ui-rounded")
    families.append("UI-Monospace")
    families.append("UI-SANS-SERIF")
    for family in families:
        assert_true(is_generic_family(family), "expected generic family: " + family)
    assert_true(not is_generic_family("Inter"))
    assert_true(not is_generic_family("IBM Plex Mono"))


def test_monospace_prefers_fixed_pitch_face_and_falls_back_otherwise() raises:
    var inter = Path(INTER_PATH).read_bytes()
    var mono = Path(MONO_PATH).read_bytes()

    var both = FontSet()
    both.add_font_bytes(inter.copy())
    both.add_font_bytes(mono^)
    both.set_fallback_family("Inter")

    var mono_face = both.select_face("monospace", 400, False)
    assert_true(Bool(mono_face), "monospace should resolve")
    assert_true(mono_face.value().is_fixed_pitch, "monospace should prefer fixed-pitch face")

    var ui_mono_face = both.select_face("UnknownMono, ui-monospace", 400, False)
    assert_true(Bool(ui_mono_face), "ui-monospace should resolve")
    assert_true(ui_mono_face.value().is_fixed_pitch, "ui-monospace should prefer fixed-pitch face")

    for generic in ["ui-sans-serif", "ui-serif", "ui-rounded"]:
        var face = both.select_face(generic, 400, False)
        assert_true(Bool(face), "ui generic fallback")
        assert_false(face.value().is_fixed_pitch, "`" + generic + "` should resolve to the proportional fallback")

    # Without any fixed-pitch face, monospace falls back to the regular fallback family.
    var proportional_only = FontSet()
    proportional_only.add_font_bytes(inter^)
    proportional_only.set_fallback_family("Inter")
    var fb = proportional_only.select_face("monospace", 400, False)
    assert_true(Bool(fb), "fallback face")
    assert_false(fb.value().is_fixed_pitch)


def test_add_font_bytes_rejects_empty_and_malformed() raises:
    var set = FontSet()
    with assert_raises():
        set.add_font_bytes(List[UInt8]())
    var junk = List[UInt8]()
    for b in "not-a-font".as_bytes():
        junk.append(b)
    with assert_raises():
        set.add_font_bytes(junk^)
    assert_true(set.is_empty())

    var inter = Path(INTER_PATH).read_bytes()
    set.add_font_bytes(inter^)
    assert_false(set.is_empty())
    var face = set.select_face("Inter", 400, False)
    assert_true(Bool(face), "Inter face")
    assert_equal(face.value().blob_slot, 0)
    assert_true(face.value().has_metrics)
    assert_true(face.value().metrics.units_per_em > 0)


def test_select_face_on_empty_set_returns_none() raises:
    var set = FontSet()
    assert_false(Bool(set.select_face("Inter", 400, False)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
