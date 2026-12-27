# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/optical_scale_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_loaded_files import ShapedRuns, VisibleRun
from rune_text_fonts.fonts_optical_scale import OpticalScales, sanitize_scale, effective_fallback_scale, optical_scale_corrections
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_scripts import ScriptFallbackMap
from rune_text_fonts.fonts_lazy_pua import Range
from rune_core.tok import Family


def put_be16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def put_be32(mut out: List[UInt8], v: Int):
    put_be16(out, (v >> 16) & 0xFFFF)
    put_be16(out, v & 0xFFFF)


def name_only_sfnt(family: String) -> List[UInt8]:
    """Minimal SFNT carrying a single Windows English UTF-16BE Family Name (name ID 1) record."""
    var utf16 = List[UInt8]()
    for cp in family.codepoints():
        put_be16(utf16, Int(cp))
    var string_offset = 6 + 12
    var name = List[UInt8]()
    for v in [0, 1, string_offset, 3, 1, 0x0409, 1, len(utf16), 0]:
        put_be16(name, v)
    for b in utf16:
        name.append(b)
    var out = List[UInt8]()
    out.append(0)
    out.append(1)
    out.append(0)
    out.append(0)
    for v in [1, 16, 0, 0]:
        put_be16(out, v)
    out.append(UInt8(ord("n")))
    out.append(UInt8(ord("a")))
    out.append(UInt8(ord("m")))
    out.append(UInt8(ord("e")))
    put_be32(out, 0)
    put_be32(out, 28)
    put_be32(out, len(name))
    for b in name:
        out.append(b)
    while len(out) % 4 != 0:
        out.append(0)
    return out^


def test_rest_clears_blob_cache_and_preserves_family_scales() raises:
    var scales = OpticalScales()
    scales.rest()
    var family = "RuneOpticalScaleRestFixture"
    var scaled = name_only_sfnt(family)
    var unscaled: List[UInt8] = [0, 0, 0, 0]
    scales.record_family_scale(family, 1.5)
    assert_equal(scales.scale_for_font(scaled, 1, 0).value(), 1.5)
    assert_false(Bool(scales.scale_for_font(unscaled, 2, 0)))
    assert_true(scales.blob_cache_len() >= 2)
    scales.rest()
    assert_equal(scales.blob_cache_len(), 0)
    assert_true(scales.has_any())
    assert_equal(scales.scale_for_family(family).value(), 1.5)
    # Re-querying repopulates the memo cache cleanly from the preserved family scale.
    assert_equal(scales.scale_for_font(scaled, 1, 0).value(), 1.5)
    assert_true(scales.blob_cache_len() >= 1)
    # Updating the family scale clears the memo cache.
    scales.record_family_scale(family, 1.75)
    assert_equal(scales.blob_cache_len(), 0)
    scales.rest()
    assert_equal(scales.blob_cache_len(), 0)
    assert_equal(scales.scale_for_font(scaled, 1, 0).value(), 1.75)
    scales.rest()
    assert_equal(scales.blob_cache_len(), 0)


def test_sanitize_and_effective_scale() raises:
    assert_false(Bool(sanitize_scale(1.0)))
    assert_false(Bool(sanitize_scale(0.0)))
    assert_false(Bool(sanitize_scale(-2.0)))
    assert_false(Bool(sanitize_scale(Float32(1e38) * Float32(100.0))))
    assert_equal(sanitize_scale(10.0).value(), 2.5)
    assert_equal(sanitize_scale(0.1).value(), 0.5)
    assert_equal(effective_fallback_scale(" microsoft himalaya ", 1.0).value(), 1.5)
    assert_equal(effective_fallback_scale("Other", Float32(1.0)).or_else(0.0), 0.0)
    assert_equal(effective_fallback_scale("Other", Float32(1.2)).value(), 1.2)


def test_no_scales_means_no_corrections() raises:
    var scales = OpticalScales()
    var layout = ShapedRuns()
    layout.visible.append(VisibleRun(0, 3, 14.0, 7, 0))
    var out = optical_scale_corrections(
        scales, FontCollection(), FamilyAliases(), ScriptFallbackMap(), List[String](), (String("A"), String("B")),
        layout, "abc", 1.0, Family.Sans(), [], List[Range](), [],
    )
    assert_equal(len(out), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
