"""Ordered execution tests for compatible featureless morx subtables."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.be import Tag
from rune_font.aat_morx_dispatch import (
    aat_morx_apply_dispatch, aat_morx_dispatch_supported,
    aat_morx_apply_dispatch_with_selectors, aat_morx_dispatch_supported_with_selectors,
    aat_morx_apply_dispatch_ranged, aat_morx_ranged_dispatch_supported,
)
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors
from rune_font.gpos import Direction
from rune_font.otl import FeatureSetting, GlyphInfo
from rune_font.shape_ranged import Feature
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def append(mut out: List[UInt8], data: List[UInt8]):
    for byte in data:
        out.append(byte)


def mixed_type0_type4(with_feature: Bool = False, reverse: Bool = False) -> List[UInt8]:
    # Type 0 rearranges [1, 2] to [2, 1]. Type 4 then maps 2 -> 3 and 1 -> 2.
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 16); pu32(body, 26); pu32(body, 38)
    pu16(body, 8); pu16(body, 1); pu16(body, 2); pu16(body, 2); pu16(body, 2)
    for index in [0, 0, 1, 0, 0, 2]:
        pu16(body, index)
    pu16(body, 0); pu16(body, 0)
    pu16(body, 1); pu16(body, 0x8000)
    pu16(body, 1); pu16(body, 0x2003)
    var type0 = List[UInt8]()
    var order_bits = UInt32(0x40000000) if reverse else UInt32(0)
    pu32(type0, 12 + len(body)); pu32(type0, Int(order_bits)); pu32(type0, 1)
    append(type0, body)
    var lookup = List[UInt8]()
    pu16(lookup, 0); pu16(lookup, 0); pu16(lookup, 2); pu16(lookup, 3)
    var type4 = List[UInt8]()
    pu32(type4, 12 + len(lookup)); pu32(type4, Int(UInt32(4) | order_bits)); pu32(type4, 1)
    append(type4, lookup)
    var chain = List[UInt8]()
    var feature_count = 1 if with_feature else 0
    pu32(chain, 0 if with_feature else 1)
    pu32(chain, 16 + feature_count * 12 + len(type0) + len(type4))
    pu32(chain, feature_count); pu32(chain, 2)
    if with_feature:
        pu16(chain, 1); pu16(chain, 2); pu32(chain, 1); pu32(chain, 0)
    append(chain, type0); append(chain, type4)
    var table = List[UInt8]()
    pu16(table, 2); pu16(table, 0); pu32(table, 1)
    append(table, chain)
    return table^


def mixed_font(with_feature: Bool = False) -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 3; head[19] = 232
    var hhea = List[UInt8](length=36, fill=0)
    hhea[34] = 0; hhea[35] = 3
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000); pu16(maxp, 4)
    var hmtx = List[UInt8]()
    for _ in range(4):
        pu16(hmtx, 500); pu16(hmtx, 0)
    var cmap_sub = List[UInt8]()
    pu16(cmap_sub, 12); pu16(cmap_sub, 0); pu32(cmap_sub, 40); pu32(cmap_sub, 0); pu32(cmap_sub, 2)
    pu32(cmap_sub, 0x61); pu32(cmap_sub, 0x61); pu32(cmap_sub, 1)
    pu32(cmap_sub, 0x62); pu32(cmap_sub, 0x62); pu32(cmap_sub, 2)
    var cmap = List[UInt8]()
    pu16(cmap, 0); pu16(cmap, 1); pu16(cmap, 3); pu16(cmap, 10); pu32(cmap, 12)
    append(cmap, cmap_sub)
    var tags = List[Tag]()
    var blobs = List[List[UInt8]]()
    tags.append(Tag.new("head")); blobs.append(head^)
    tags.append(Tag.new("hhea")); blobs.append(hhea^)
    tags.append(Tag.new("maxp")); blobs.append(maxp^)
    tags.append(Tag.new("hmtx")); blobs.append(hmtx^)
    tags.append(Tag.new("cmap")); blobs.append(cmap^)
    tags.append(Tag.new("morx")); blobs.append(mixed_type0_type4(with_feature))
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tag = tags[j]; tags[j] = tags[j - 1]; tags[j - 1] = tag
            var blob = blobs[j].copy(); blobs[j] = blobs[j - 1].copy(); blobs[j - 1] = blob^
            j -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000); pu16(out, len(tags)); pu16(out, 0); pu16(out, 0); pu16(out, 0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        pu32(out, Int(tags[i].to_u32())); pu32(out, 0); pu32(out, offset); pu32(out, len(blobs[i]))
        offset += (len(blobs[i]) + 3) & ~3
    for blob in blobs:
        append(out, blob)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def type5_table() -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 20); pu32(body, 30); pu32(body, 42); pu32(body, 66)
    pu16(body, 8); pu16(body, 1); pu16(body, 2); pu16(body, 2); pu16(body, 2)
    for index in [0, 0, 1, 0, 0, 2]:
        pu16(body, index)
    for value in [0, 0, 0xFFFF, 0xFFFF, 1, 0x8000, 0xFFFF, 0xFFFF, 1, 0x21, 1, 0]:
        pu16(body, value)
    pu16(body, 8); pu16(body, 9)
    var sub = List[UInt8]()
    pu32(sub, 12 + len(body)); pu32(sub, 5); pu32(sub, 1)
    append(sub, body)
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 16 + len(sub)); pu32(chain, 0); pu32(chain, 1)
    append(chain, sub)
    var table = List[UInt8]()
    pu16(table, 2); pu16(table, 0); pu32(table, 1)
    append(table, chain)
    return table^


def test_dispatch_runs_supported_mixed_subtables_in_chain_order() raises:
    var table = mixed_type0_type4()
    assert_true(aat_morx_dispatch_supported(Span(table), False))
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(0)))
    glyphs.append(GlyphInfo(UInt16(2), UInt32(1)))
    var budget = UInt32(100)
    assert_true(aat_morx_apply_dispatch(Span(table), False, glyphs, budget))
    assert_equal(len(glyphs), 2)
    assert_equal(Int(glyphs[0].gid), 3)
    assert_equal(Int(glyphs[1].gid), 2)


def test_shape_plan_runs_mixed_morx_chain() raises:
    var bytes = mixed_font()
    var font = FontRef(bytes^)
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr)
    assert_true(plan.use_morx_dispatch)
    var shaped = plan.shape(font, "ab")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 3)
    assert_equal(Int(shaped[1].gid), 2)


def test_dispatch_rejects_unsupported_mixed_chain_before_mutating() raises:
    var table = mixed_type0_type4()
    table[31] = 3
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(0)))
    glyphs.append(GlyphInfo(UInt16(2), UInt32(1)))
    var budget = UInt32(100)
    assert_true(not aat_morx_apply_dispatch(Span(table), False, glyphs, budget))
    assert_equal(Int(glyphs[0].gid), 1)
    assert_equal(Int(glyphs[1].gid), 2)


def test_dispatch_runs_type5_insertion_table() raises:
    var table = type5_table()
    assert_true(aat_morx_dispatch_supported(Span(table), False))
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(10)))
    glyphs.append(GlyphInfo(UInt16(2), UInt32(20)))
    var budget = UInt32(100)
    assert_true(aat_morx_apply_dispatch(Span(table), False, glyphs, budget))
    assert_equal(len(glyphs), 4)
    assert_equal(Int(glyphs[1].gid), 8)
    assert_equal(Int(glyphs[3].gid), 9)


def test_dispatch_resolves_global_morx_feature_selector() raises:
    var table = mixed_type0_type4(True)
    var no_selectors = List[AatFeatureSelection]()
    assert_true(not aat_morx_dispatch_supported_with_selectors(Span(table), False, Span(no_selectors)))
    var settings = List[FeatureSetting]()
    settings.append(FeatureSetting(Tag.new("liga"), UInt32(1)))
    var feat = List[UInt8]()
    var selectors = aat_feature_settings_to_aat_selectors(Span(settings), Span(feat))
    assert_equal(len(selectors), 1)
    assert_equal(Int(selectors[0].feature_type), 1)
    assert_equal(Int(selectors[0].selector), 2)
    assert_true(aat_morx_dispatch_supported_with_selectors(Span(table), False, Span(selectors)))
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(0)))
    glyphs.append(GlyphInfo(UInt16(2), UInt32(1)))
    var budget = UInt32(100)
    assert_true(aat_morx_apply_dispatch_with_selectors(Span(table), False, Span(selectors), glyphs, budget))
    assert_equal(Int(glyphs[0].gid), 3)
    assert_equal(Int(glyphs[1].gid), 2)


def test_dispatch_restores_coverage_reversed_glyph_order() raises:
    var table = mixed_type0_type4(False, True)
    assert_true(aat_morx_dispatch_supported(Span(table), False))
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(0)))
    glyphs.append(GlyphInfo(UInt16(2), UInt32(1)))
    var budget = UInt32(100)
    assert_true(aat_morx_apply_dispatch(Span(table), False, glyphs, budget))
    assert_equal(Int(glyphs[0].gid), 3)
    assert_equal(Int(glyphs[1].gid), 2)


def test_ranged_dispatch_applies_feature_only_inside_cluster_range() raises:
    var table = mixed_type0_type4(True)
    assert_true(aat_morx_ranged_dispatch_supported(Span(table), False))
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("liga"), UInt32(1), 10, 20))
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(UInt16(1), UInt32(5)))
    glyphs.append(GlyphInfo(UInt16(1), UInt32(10)))
    glyphs.append(GlyphInfo(UInt16(1), UInt32(20)))
    var feat = List[UInt8]()
    var budget = UInt32(100)
    assert_true(aat_morx_apply_dispatch_ranged(
        Span(table), False, Span(features), Span(feat), glyphs, budget,
    ))
    assert_equal(Int(glyphs[0].gid), 1)
    assert_equal(Int(glyphs[1].gid), 2)
    assert_equal(Int(glyphs[2].gid), 1)


def test_shape_plan_applies_global_morx_feature_setting() raises:
    var bytes = mixed_font(True)
    var font = FontRef(bytes^)
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), UInt32(1)))
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr, features)
    assert_true(plan.use_morx_dispatch)
    var shaped = plan.shape(font, "ab")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 3)
    assert_equal(Int(shaped[1].gid), 2)


def test_shape_plan_skips_disabled_morx_feature_subtable() raises:
    var bytes = mixed_font(True)
    var font = FontRef(bytes^)
    var features = List[FeatureSetting]()
    features.append(FeatureSetting(Tag.new("liga"), UInt32(0)))
    var plan = ShapePlan(font, Tag.new("latn"), Direction.Ltr, features)
    assert_true(not plan.use_morx_dispatch)
    var shaped = plan.shape(font, "ab")
    assert_equal(len(shaped), 2)
    assert_equal(Int(shaped[0].gid), 1)
    assert_equal(Int(shaped[1].gid), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
