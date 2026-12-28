from std.testing import TestSuite, assert_equal

from rune_font.hangul_lookup_stage import hangul_gpos_lookup_entry, hangul_gsub_lookup_entry
from rune_font.otl import LookupEntry


def _entry() -> LookupEntry:
    return LookupEntry(7, 3, True, 99, 0x1234, 9)


def test_hangul_gsub_stage_decisions_update_production_lookup_records() raises:
    for pair in [
        ("ccmp", 0, 0), ("locl", 0, 0),
        ("ljmo", 1, 1 << 8), ("vjmo", 1, 1 << 9), ("tjmo", 1, 1 << 10),
        ("rlig", 2, 0), ("rclt", 2, 0), ("liga", 2, 0), ("clig", 2, 0),
        ("calt", 2, 1 << 30),
    ]:
        var result = hangul_gsub_lookup_entry(pair[0], _entry())
        assert_equal(result is not None, True)
        var lookup = result.value()
        assert_equal(Int(lookup.stage), pair[1])
        assert_equal(Int(lookup.mask), pair[2])
        assert_equal(Int(lookup.index), 7)
        assert_equal(Int(lookup.value), 3)
        assert_equal(lookup.only_rtlm, True)
        assert_equal(Int(lookup.feat_mask), 0x1234)

    assert_equal(hangul_gsub_lookup_entry("kern", _entry()) is not None, False)


def test_hangul_gpos_records_are_global_stage_zero() raises:
    for tag in ["kern", "mark", "mkmk"]:
        var result = hangul_gpos_lookup_entry(tag, _entry())
        assert_equal(result is not None, True)
        assert_equal(Int(result.value().stage), 0)
        assert_equal(Int(result.value().mask), 0)
    assert_equal(hangul_gpos_lookup_entry("calt", _entry()) is not None, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
