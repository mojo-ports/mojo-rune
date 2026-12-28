"""Focused tests for grouped per-cluster morx decisions."""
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


def feature_record(mut out: List[UInt8], selector: Int, enable: Int, disable: Int):
    pu16(out, 6)
    pu16(out, selector)
    pu32(out, enable)
    pu32(out, disable)


def make_chain() -> List[UInt8]:
    var chain = List[UInt8]()
    pu32(chain, 1)
    pu32(chain, 16 + 2 * 12 + 4 * 12)
    pu32(chain, 2)
    pu32(chain, 4)
    feature_record(chain, 0, 2, 0xFFFFFFFD)
    feature_record(chain, 1, 4, 0xFFFFFFFB)
    pu32(chain, 12); pu32(chain, 0x20000002); pu32(chain, 1)
    pu32(chain, 12); pu32(chain, 0x20000004); pu32(chain, 2)
    pu32(chain, 12); pu32(chain, 0x20000002); pu32(chain, 4)
    pu32(chain, 12); pu32(chain, 0x80000005); pu32(chain, 4)
    return chain^


def make_exclusive_feat() -> List[UInt8]:
    var feat = List[UInt8]()
    pu32(feat, 0x00010000); pu16(feat, 1); pu16(feat, 0); pu32(feat, 0)
    pu16(feat, 6); pu16(feat, 0); pu32(feat, 24); pu16(feat, 0x8000); pu16(feat, 0)
    return feat^


def test_overlapping_ranges_group_by_exclusive_flags_and_eligibility() raises:
    var chain = make_chain()
    var feat = make_exclusive_feat()
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 1, 5))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 3, 8))
    var clusters = List[UInt32]()
    clusters.append(UInt32(0)); clusters.append(UInt32(0))
    clusters.append(UInt32(1)); clusters.append(UInt32(1))
    clusters.append(UInt32(2)); clusters.append(UInt32(3))
    clusters.append(UInt32(4)); clusters.append(UInt32(4))
    clusters.append(UInt32(5)); clusters.append(UInt32(6))
    clusters.append(UInt32(7)); clusters.append(UInt32(8))
    clusters.append(UInt32(8)); clusters.append(UInt32(9))
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 4)
    assert_equal(Int(plan.value().groups[0].glyph_start), 0)
    assert_equal(Int(plan.value().groups[0].glyph_end), 2)
    assert_equal(Int(plan.value().groups[0].active_flags), 1)
    assert_equal(Int(plan.value().groups[1].glyph_start), 2)
    assert_equal(Int(plan.value().groups[1].glyph_end), 5)
    assert_equal(Int(plan.value().groups[1].active_flags), 3)
    assert_true(plan.value().groups[1].subtables[1].eligible)
    assert_false(plan.value().groups[1].subtables[2].eligible)
    assert_equal(Int(plan.value().groups[2].glyph_start), 5)
    assert_equal(Int(plan.value().groups[2].glyph_end), 11)
    assert_equal(Int(plan.value().groups[2].active_flags), 5)
    assert_true(plan.value().groups[2].subtables[2].eligible)
    assert_false(plan.value().groups[2].subtables[1].eligible)
    assert_false(plan.value().groups[2].subtables[3].eligible)
    assert_equal(Int(plan.value().groups[3].glyph_start), 11)
    assert_equal(Int(plan.value().groups[3].glyph_end), 14)
    assert_equal(Int(plan.value().groups[3].active_flags), 1)


def test_non_overlapping_ranges_keep_default_gaps_as_separate_groups() raises:
    var chain = make_chain()
    var feat = make_exclusive_feat()
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("tnum"), 1, 1, 3))
    features.append(Feature.with_range(Tag.new("pnum"), 1, 5, 7))
    var clusters = List[UInt32]()
    for cluster in range(9):
        clusters.append(UInt32(cluster))
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 5)
    assert_equal(Int(plan.value().groups[1].glyph_start), 1)
    assert_equal(Int(plan.value().groups[1].glyph_end), 3)
    assert_equal(Int(plan.value().groups[1].active_flags), 3)
    assert_equal(Int(plan.value().groups[2].glyph_start), 3)
    assert_equal(Int(plan.value().groups[2].glyph_end), 5)
    assert_equal(Int(plan.value().groups[2].active_flags), 1)
    assert_equal(Int(plan.value().groups[3].active_flags), 5)


def test_overlapping_exclusive_selector_order_is_preserved() raises:
    var chain = make_chain()
    var feat = make_exclusive_feat()
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("pnum"), 1, 0, 1))
    features.append(Feature.with_range(Tag.new("tnum"), 1, 0, 1))
    var clusters = List[UInt32]()
    clusters.append(UInt32(0))
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 1)
    assert_equal(Int(plan.value().groups[0].active_flags), 3)


def test_empty_clusters_make_an_empty_plan_and_bad_chain_fails() raises:
    var chain = make_chain()
    var features = List[Feature]()
    var feat = make_exclusive_feat()
    var empty = List[UInt32]()
    var plan = aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(empty), False)
    assert_true(plan)
    assert_equal(len(plan.value().groups), 0)
    chain[7] = 16
    var clusters = List[UInt32]()
    clusters.append(UInt32(0))
    assert_false(aat_morx_plan_clusters(Span(chain), Span(features), Span(feat), Span(clusters), False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
