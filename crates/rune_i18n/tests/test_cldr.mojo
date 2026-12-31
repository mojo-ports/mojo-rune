# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream CLDR tests, ported as-is where they need only `Decimal` (2 of 10).

Not ported yet (reason): likely_subtags_and_fallback_chains_match_cldr, bcp47_rejects_malformed_tags_and_extracts_numsys,
cardinal_plurals_cover_cldr_families_and_huge_decimals, ordinal_plurals_cover_cldr_families,
decimal_formatting_respects_grouping_min_affixes_and_numsys, list_formatting_covers_locales_suffixes_and_phonetic_rules,
extended_likely_subtags_and_language_first_plural_fallback, strict_unicode_ext_validation_and_numsys_aware_symbols.
They need the CLDR likely-subtag table, plural rules, list patterns and LocaleFormats (cldr/likely, cldr/plurals,
cldr/lists, cldr/numbers, format.rs), which are open in step 82.7 and 82.8.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from std.math import nan
from rune_i18n.decimal import Decimal, FloatPrecision, Sign


def dec(s: String) raises -> Decimal:
    return Decimal.try_from_str(s)


def fmt(d: Decimal) -> String:
    return d.__str__()


def test_decimal_round_trip_rounding_trim_and_pow10() raises:
    var d = Decimal.try_from_f64_round_trip(1.235)
    assert_equal(fmt(d), "1.235")
    d.round_half_expand(-2)
    assert_equal(fmt(d), "1.24")

    var neg = Decimal.try_from_f64_round_trip(-1.235)
    neg.round_half_expand(-2)
    assert_equal(fmt(neg), "-1.24")

    var carry = Decimal.try_from_f64_round_trip(9.999)
    carry.round_half_expand(-2)
    assert_equal(fmt(carry), "10.00")
    carry.trim_end()
    assert_equal(fmt(carry), "10")

    var whole = dec("1235")
    whole.round_half_expand(1)
    assert_equal(fmt(whole), "1240")

    var small = dec("4")
    small.round_half_expand(1)
    assert_equal(fmt(small), "0")

    var neg_zero = Decimal.try_from_f64_round_trip(-0.0)
    assert_equal(fmt(neg_zero), "-0")
    assert_true(neg_zero.is_zero())
    neg_zero.trim_end()
    assert_equal(fmt(neg_zero), "-0")

    var tiny_neg = Decimal.try_from_f64_round_trip(-0.001)
    tiny_neg.round_half_expand(-2)
    tiny_neg.trim_end()
    assert_equal(fmt(tiny_neg), "-0")

    var raised = False
    try:
        _ = Decimal.try_from_f64_round_trip(nan[DType.float64]())
    except:
        raised = True
    assert_true(raised)

    var p = dec("123.45")
    p.multiply_pow10(-2)
    assert_equal(fmt(p), "1.2345")
    p.multiply_pow10(-3)
    assert_equal(fmt(p), "0.0012345")
    p.multiply_pow10(5)
    assert_equal(fmt(p), "123.45")
    p.multiply_pow10(3)
    assert_equal(fmt(p), "123450")

    var z = Decimal.from_int(0)
    z.multiply_pow10(-2)
    assert_equal(fmt(z), "0.00")
    z.trim_end()
    assert_equal(fmt(z), "0")
    z.multiply_pow10(3)
    assert_equal(fmt(z), "0")


def test_decimal_sign_rounding_modes_magnitudes_and_scale_bounds() raises:
    var d = Decimal.try_from_f64(-12.345, FloatPrecision.RoundTrip)
    assert_true(d.sign() == Sign.Negative)
    assert_equal(fmt(d.absolute()), "12.345")
    assert_true(d.absolute().sign() == Sign.Unsigned)
    d.set_sign(Sign.Positive)
    assert_equal(fmt(d), "+12.345")
    assert_true(d.sign() == Sign.Positive)
    d.set_sign(Sign.Unsigned)
    assert_equal(fmt(d), "12.345")

    # round / trunc / ceil / floor across signs and positive positions
    var cases = List[Tuple[String, Int, String, String, String, String]]()
    cases.append(("1.2", 0, "1", "1", "2", "1"))
    cases.append(("1.5", 0, "2", "1", "2", "1"))
    cases.append(("-1.2", 0, "-1", "-1", "-1", "-2"))
    cases.append(("-1.5", 0, "-2", "-1", "-1", "-2"))
    cases.append(("-1.0", 0, "-1", "-1", "-1", "-1"))
    cases.append(("-0.2", 0, "-0", "-0", "-0", "-1"))
    cases.append(("0.5", 1, "0", "0", "10", "0"))
    cases.append(("-0.5", 1, "-0", "-0", "-0", "-10"))
    cases.append(("4", 2, "0", "0", "100", "0"))
    cases.append(("-4", 2, "-0", "-0", "-0", "-100"))
    for i in range(len(cases)):
        ref c = cases[i]
        var dr = dec(c[0])
        var dt = dec(c[0])
        var dc = dec(c[0])
        var df = dec(c[0])
        dr.round(c[1])
        dt.trunc(c[1])
        dc.ceil(c[1])
        df.floor(c[1])
        assert_equal(fmt(dr), c[2])
        assert_equal(fmt(dt), c[3])
        assert_equal(fmt(dc), c[4])
        assert_equal(fmt(df), c[5])

    # nonzero_magnitude_start / end
    assert_equal(dec("012.340").nonzero_magnitude_start(), 1)
    assert_equal(dec("012.340").nonzero_magnitude_end(), -2)
    assert_equal(dec("0.0050").nonzero_magnitude_start(), -3)
    assert_equal(dec("0.0050").nonzero_magnitude_end(), -3)
    assert_equal(dec("500").nonzero_magnitude_start(), 2)
    assert_equal(dec("500").nonzero_magnitude_end(), 2)
    assert_equal(dec("0").nonzero_magnitude_start(), 0)
    assert_equal(dec("0").nonzero_magnitude_end(), 0)

    # Repeated multiply_pow10(i16::MIN) exceeds u16::MAX exactly without dropping, then clamps
    var big = Decimal.from_int(1)
    big.multiply_pow10(-32768)
    big.multiply_pow10(-32768)
    var s2 = fmt(big)
    assert_equal(s2.byte_length() - 2, 65536)  # "0." + 65,536 fractional digits
    assert_true(s2.endswith("1"))

    # Exceeding MAX_SCALE clamps explicitly to MAX_SCALE (131,072) fractional digits
    big.multiply_pow10(-32768)
    big.multiply_pow10(-32768)
    assert_equal(fmt(big).byte_length() - 2, 131072)
    big.multiply_pow10(-32768)
    assert_equal(fmt(big).byte_length() - 2, 131072)

    # checked_multiply_pow10 returns false without mutating when out of bounds
    var checked = dec("1.5")
    assert_false(checked.checked_multiply_pow10(-2147483648))
    assert_false(checked.checked_multiply_pow10(2147483647))
    assert_equal(fmt(checked), "1.5")
    assert_true(checked.checked_multiply_pow10(-2))
    assert_equal(fmt(checked), "0.015")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
