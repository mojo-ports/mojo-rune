"""Focused tests for per-cluster morx chain feature decisions."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.shape_ranged import Feature
from rune_font.aat_morx_ranged_selection import aat_morx_select_chain_for_cluster

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def make_chain(two_selectors: Bool = False) -> List[UInt8]:
    var chain = List[UInt8]()
    var feature_count = 2 if two_selectors else 1
    var sub_count = 1
    pu32(chain, 1); pu32(chain, 16 + feature_count * 12 + sub_count * 12)
    pu32(chain, feature_count); pu32(chain, sub_count)
    pu16(chain, 1); pu16(chain, 2); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    if two_selectors:
        pu16(chain, 1); pu16(chain, 3); pu32(chain, 0); pu32(chain, 0xFFFFFFFD)
    pu32(chain, 12); pu32(chain, 2); pu32(chain, 2)
    return chain^

def test_ranged_feature_changes_only_matching_cluster() raises:
    var chain = make_chain()
    var features = List[Feature]()
    features.append(Feature.with_range(Tag.new("liga"), 1, 2, 8))
    var feat = List[UInt8]()
    var inside = aat_morx_select_chain_for_cluster(Span(chain), Span(features), Span(feat), 5, False)
    assert_true(inside); assert_equal(Int(inside.value().active_flags), 3)
    assert_true(inside.value().subtables[0].eligible)
    var outside = aat_morx_select_chain_for_cluster(Span(chain), Span(features), Span(feat), 9, False)
    assert_true(outside); assert_equal(Int(outside.value().active_flags), 1)
    assert_false(outside.value().subtables[0].eligible)

def test_feature_order_replays_overlapping_ranges() raises:
    var chain = make_chain(True)
    var features = List[Feature]()
    features.append(Feature.on(Tag.new("liga")))
    features.append(Feature.with_range(Tag.new("liga"), 0, 5, 6))
    var feat = List[UInt8]()
    var before = aat_morx_select_chain_for_cluster(Span(chain), Span(features), Span(feat), 4, False)
    var overlap = aat_morx_select_chain_for_cluster(Span(chain), Span(features), Span(feat), 5, False)
    assert_true(before); assert_equal(Int(before.value().active_flags), 3)
    assert_true(before.value().subtables[0].eligible)
    assert_true(overlap); assert_equal(Int(overlap.value().active_flags), 1)
    assert_false(overlap.value().subtables[0].eligible)

def test_ranged_selection_rejects_malformed_chain() raises:
    var chain = make_chain()
    chain[4] = 0; chain[5] = 0; chain[6] = 0; chain[7] = 16
    var features = List[Feature](); var feat = List[UInt8]()
    assert_false(aat_morx_select_chain_for_cluster(Span(chain), Span(features), Span(feat), 2, False))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
