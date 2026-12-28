"""Focused adjacent-cluster replay across ranged exclusive AAT selectors."""
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_cluster_plan import aat_morx_plan_clusters


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def make_chain() -> List[UInt8]:
    var chain = List[UInt8]()
    pu32(chain, 1)
    pu32(chain, 16 + 2 * 12 + 2 * 12)
    pu32(chain, 2)
    pu32(chain, 2)
    pu16(chain, 6); pu16(chain, 0); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    pu16(chain, 6); pu16(chain, 1); pu32(chain, 4); pu32(chain, 0xFFFFFFFB)
    pu32(chain, 12); pu32(chain, 0x20000002); pu32(chain, 2)
    pu32(chain, 12); pu32(chain, 0x20000004); pu32(chain, 4)
    return chain^


def make_exclusive_feat() -> List[UInt8]:
    var feat = List[UInt8]()
    pu32(feat, 0x00010000); pu16(feat, 1); pu16(feat, 0); pu32(feat, 0)
    pu16(feat, 6); pu16(feat, 0); pu32(feat, 24); pu16(feat, 0x8000); pu16(feat, 0)
    return feat^


def test_adjacent_ranges_replay_exclusive_selectors_at_half_open_boundary() raises:
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 10, 12))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 12, 13))
    var clusters = List[UInt32]()
    clusters.append(UInt32(9)); clusters.append(UInt32(10)); clusters.append(UInt32(11))
    clusters.append(UInt32(12)); clusters.append(UInt32(12))
    var chain = make_chain()
    var feat = make_exclusive_feat()
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 3)
    assert_equal(Int(plan.value().groups[0].glyph_start), 0)
    assert_equal(Int(plan.value().groups[0].glyph_end), 1)
    assert_equal(Int(plan.value().groups[0].active_flags), 1)
    assert_equal(Int(plan.value().groups[1].glyph_start), 1)
    assert_equal(Int(plan.value().groups[1].glyph_end), 3)
    assert_equal(Int(plan.value().groups[1].active_flags), 3)
    assert_true(plan.value().groups[1].subtables[0].eligible)
    assert_equal(Int(plan.value().groups[2].glyph_start), 3)
    assert_equal(Int(plan.value().groups[2].glyph_end), 5)
    assert_equal(Int(plan.value().groups[2].active_flags), 5)
    assert_false(plan.value().groups[2].subtables[0].eligible)
    assert_true(plan.value().groups[2].subtables[1].eligible)


def test_overlap_order_and_gap_restore_default_flags() raises:
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 10, 13))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 12, 14))
    features.append(Feature.with_range(Tag.new("tnum"), 1, 16, 17))
    var clusters = List[UInt32]()
    for cluster in range(9, 18):
        clusters.append(UInt32(cluster))
    var chain = make_chain()
    var feat = make_exclusive_feat()
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 6)
    assert_equal(Int(plan.value().groups[1].glyph_start), 1)
    assert_equal(Int(plan.value().groups[1].glyph_end), 3)
    assert_equal(Int(plan.value().groups[1].active_flags), 3)
    assert_equal(Int(plan.value().groups[2].glyph_start), 3)
    assert_equal(Int(plan.value().groups[2].glyph_end), 5)
    assert_equal(Int(plan.value().groups[2].first_cluster), 12)
    assert_equal(Int(plan.value().groups[2].last_cluster), 13)
    assert_equal(Int(plan.value().groups[2].active_flags), 5)
    assert_false(plan.value().groups[2].subtables[0].eligible)
    assert_true(plan.value().groups[2].subtables[1].eligible)
    assert_equal(Int(plan.value().groups[3].first_cluster), 14)
    assert_equal(Int(plan.value().groups[3].last_cluster), 15)
    assert_equal(Int(plan.value().groups[3].active_flags), 1)
    assert_equal(Int(plan.value().groups[4].active_flags), 3)
    assert_equal(Int(plan.value().groups[5].active_flags), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
