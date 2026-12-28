"""Focused tests for morx per-chain feature-mask and subtable decisions."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_morx_feature_decision import aat_morx_chain_feature_decision

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def make_chain(feature_count: Int = 1) -> List[UInt8]:
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 28); pu32(chain, feature_count); pu32(chain, 0)
    pu16(chain, 1); pu16(chain, 2); pu32(chain, 2); pu32(chain, 0xFFFFFFFD)
    return chain^

def test_chain_feature_selector_updates_active_mask() raises:
    var chain = make_chain()
    var selectors = List[AatFeatureSelection]()
    selectors.append(AatFeatureSelection(1, 2, False))
    var decision = aat_morx_chain_feature_decision(Span(chain), Span(selectors), 0, 2, False, False)
    assert_true(decision)
    assert_equal(Int(decision.value().active_flags), 3)
    assert_true(decision.value().subtable_eligible)
    var no_selectors = List[AatFeatureSelection]()
    var disabled = aat_morx_chain_feature_decision(Span(chain), Span(no_selectors), 0, 2, False, False)
    assert_true(disabled); assert_equal(Int(disabled.value().active_flags), 1)
    assert_false(disabled.value().subtable_eligible)

def test_ranged_and_direction_decisions_are_exposed() raises:
    var chain = make_chain()
    var selectors = List[AatFeatureSelection]()
    var ranged = aat_morx_chain_feature_decision(Span(chain), Span(selectors), 0x40000000, 2, True, False)
    assert_true(ranged); assert_true(ranged.value().subtable_eligible)
    assert_true(ranged.value().reverse_glyphs)
    var vertical = aat_morx_chain_feature_decision(Span(chain), Span(selectors), 0x80000000, 1, True, False)
    assert_true(vertical); assert_false(vertical.value().subtable_eligible)

def test_malformed_feature_record_range_is_rejected() raises:
    var chain = make_chain(2)
    var selectors = List[AatFeatureSelection]()
    var decision = aat_morx_chain_feature_decision(Span(chain), Span(selectors), 0, 1, False, False)
    assert_false(decision)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
