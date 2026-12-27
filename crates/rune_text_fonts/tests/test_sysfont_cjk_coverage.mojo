from std.testing import TestSuite, assert_false, assert_true

from rune_font.sfnt import FontRef
from rune_text_fonts.sysfont_cjk_coverage import cmap_subtable_covers_cjk, face_covers_cjk, is_cjk


def test_cjk_ranges_include_punctuation_and_supplementary_planes() raises:
    assert_true(is_cjk(0x2FF0))
    assert_true(is_cjk(0x303F))
    assert_true(is_cjk(0x20000))
    assert_true(is_cjk(0x3FFFF))
    assert_false(is_cjk(0x2FE0))
    assert_false(is_cjk(0x1FFFF))
    assert_false(is_cjk(0x40000))


def test_cjk_coverage_requires_a_nonzero_glyph() raises:
    var segment: List[UInt8] = [
        0, 4, 0, 26, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0,
        0x4E, 0x01, 0, 0, 0x4E, 0x01, 0xFF, 0xFF, 0, 2, 0, 1,
    ]
    assert_false(cmap_subtable_covers_cjk(segment).value())
    segment[25] = 2
    assert_true(cmap_subtable_covers_cjk(segment).value())

    var group: List[UInt8] = [
        0, 12, 0, 0, 0, 0, 0, 28, 0, 0, 0, 0, 0, 0, 0, 1,
        0, 2, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0,
    ]
    assert_true(cmap_subtable_covers_cjk(group).value())
    group[1] = 13
    assert_false(cmap_subtable_covers_cjk(group).value())
    group[27] = 1
    assert_true(cmap_subtable_covers_cjk(group).value())
    group[7] = 27
    assert_false(Bool(cmap_subtable_covers_cjk(group)))


def test_latin_face_does_not_cover_cjk() raises:
    var face = FontRef(open("upstream/src/crates/rune/assets/Inter-Regular.ttf", "r").read_bytes())
    assert_false(face_covers_cjk(face))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
