# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream CLDR tests (all 10), ported as-is.

Port notes: plural categories are the `PLURAL_*` integer constants; `LocaleFormats` is the Mojo struct of
`format/locale_formats.mojo` (list items are `List[String]`, `decimal` raises for NaN / infinity);
`negotiate` returns `Optional[Int]`, wrapped by `neg` as -1 for `None`; the fallback chain is the list
returned by `fallback_chain`, compared as one `|` joined string.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from std.math import nan
from rune_core.locale import DecimalSymbols
from rune_i18n.cldr.fallback import fallback_chain
from rune_i18n.cldr.mod import Resolved, parse_maximized_tag
from rune_i18n.cldr.types import Region, Script, locale_parse_or_und, locale_und
from rune_i18n.decimal import Decimal, FloatPrecision, Sign
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import PLURAL_ZERO, PLURAL_ONE, PLURAL_TWO, PLURAL_FEW, PLURAL_MANY, PLURAL_OTHER
from rune_i18n.locale import negotiate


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


def opt_script(o: Optional[Script]) -> String:
    if o:
        return o.value().text
    return ""


def opt_region(o: Optional[Region]) -> String:
    if o:
        return o.value().text
    return ""


def check_max(input: String, l: String, s: String, r: String) raises:
    var parsed = parse_maximized_tag(input)
    assert_true(Bool(parsed), "failed to parse " + input)
    var p = parsed.value().copy()
    assert_equal(p.max_language.as_str(), l, input + " lang")
    assert_equal(opt_script(p.max_script), s, input + " script")
    assert_equal(opt_region(p.max_region), r, input + " region")


def chain(tag: String) -> String:
    var parts = fallback_chain(locale_parse_or_und(tag))
    return String("|").join(parts)


def numsys_of(tag: String) -> String:
    var id = locale_parse_or_und(tag)
    if id.numsys:
        return id.numsys.value().as_str()
    return ""


def check_card(loc: String, num: String, expected: Int) raises:
    var f = LocaleFormats(loc)
    assert_equal(f.plural_decimal(dec(num)), expected, loc + " cardinal(" + num + ")")


def check_ord(loc: String, n: UInt64, expected: Int) raises:
    assert_equal(LocaleFormats(loc).ordinal(n), expected, loc + " ordinal(" + String(n) + ")")


def neg(preferred: List[String], supported: List[String]) -> Int:
    var r = negotiate(preferred, supported)
    if r:
        return r.value()
    return -1


def test_likely_subtags_and_fallback_chains_match_cldr() raises:
    check_max("zh-TW", "zh", "Hant", "TW")
    check_max("zh-HK", "zh", "Hant", "HK")
    check_max("zh-CN", "zh", "Hans", "CN")
    check_max("zh-Hant", "zh", "Hant", "TW")
    check_max("zh", "zh", "Hans", "CN")
    check_max("yue-CN", "yue", "Hans", "CN")
    check_max("yue", "yue", "Hant", "HK")
    check_max("pa-PK", "pa", "Arab", "PK")
    check_max("pa-IN", "pa", "Guru", "IN")
    check_max("sr-ME", "sr", "Latn", "ME")
    check_max("sr-RS", "sr", "Cyrl", "RS")
    check_max("sr-Latn", "sr", "Latn", "RS")
    check_max("nb", "nb", "Latn", "NO")
    check_max("nn", "nn", "Latn", "NO")
    check_max("no", "no", "Latn", "NO")
    check_max("ca", "ca", "Latn", "ES")
    check_max("und-TW", "zh", "Hant", "TW")
    check_max("und-Hant", "zh", "Hant", "TW")
    check_max("und-Latn-US", "en", "Latn", "US")
    check_max("und", "und", "", "")
    check_max("en-Zzzz-ZZ", "en", "Latn", "US")

    assert_equal(chain("en-DE"), "en-DE|en-150|en-001|en|und")
    assert_equal(chain("en-GB"), "en-GB|en-001|en|und")
    assert_equal(chain("es-MX"), "es-MX|es-419|es|und")
    assert_equal(chain("pt-AO"), "pt-AO|pt-PT|pt|und")
    assert_equal(chain("nb-NO"), "nb-NO|nb|no|und")
    assert_equal(chain("sr-ME"), "sr-ME|sr-Latn|und")
    assert_equal(chain("sr-Latn-ME"), "sr-ME|sr-Latn|und")
    assert_equal(chain("sr-Cyrl-ME"), "sr-Cyrl-ME|sr|und")
    assert_equal(chain("zh-TW"), "zh-TW|zh-Hant|und")
    assert_equal(chain("zh-Hans-TW"), "zh-Hans-TW|zh|und")
    assert_equal(chain("hi-Latn-IN"), "hi-Latn-IN|hi-Latn|en-IN|en-001|en|und")


def test_bcp47_rejects_malformed_tags_and_extracts_numsys() raises:
    var bad: List[String] = [
        "",
        "e",
        "12",
        "en-",
        "en--US",
        "en_US",
        "en-u",
        "en-x",
        "en-a-foo-a-bar",
        "en-u-123456789",
        "ca-ES-valencia-valencia",
    ]
    for tag in bad:
        assert_false(Bool(parse_maximized_tag(tag)), "expected invalid tag: " + tag)

    assert_true(Bool(parse_maximized_tag("en-x-a-b")))
    assert_true(Bool(parse_maximized_tag("en-u-nu-thai")))
    assert_equal(numsys_of("en-u-ca-gregory-nu-THAI"), "thai")
    assert_equal(numsys_of("en-u-nu-latn-nu-arab"), "latn")
    assert_equal(numsys_of("en-x-nu-thai"), "")


def test_extended_likely_subtags_and_language_first_plural_fallback() raises:
    # Full CLDR likelySubtags (Chakma, Atikamekw, etc.)
    assert_equal(neg(["ccp"], ["ccp-Cakm-BD"]), 0)
    assert_equal(neg(["ccp-Cakm-BD"], ["ccp"]), 0)
    assert_equal(neg(["atj"], ["atj-Latn-CA"]), 0)
    assert_equal(neg(["hak-TW"], ["hak-Hant-TW"]), 0)

    # Non-default script locales fall back to their base language for plurals (not `und`)
    var locs: List[String] = ["sr-Latn", "sr-ME", "bs-Cyrl"]
    for loc in locs:
        var f = LocaleFormats(loc)
        assert_equal(f.plural(1), PLURAL_ONE, loc + " plural(1)")
        assert_equal(f.plural(2), PLURAL_FEW, loc + " plural(2)")
        assert_equal(f.plural(5), PLURAL_OTHER, loc + " plural(5)")
    assert_equal(LocaleFormats("az-Arab").plural(1), PLURAL_ONE)
    assert_equal(LocaleFormats("az-Arab").plural(2), PLURAL_OTHER)
    assert_equal(LocaleFormats("uz-Arab").plural(1), PLURAL_ONE)
    assert_equal(LocaleFormats("pa-PK").plural(0), PLURAL_ONE)
    assert_equal(LocaleFormats("hi-Latn").plural(0), PLURAL_ONE)
    assert_equal(LocaleFormats("uk-Latn").ordinal(3), PLURAL_FEW)

    # Lists still respect script inheritance (`sr-ME` -> `sr-Latn`, Latin `i` not Cyrillic `и`)
    assert_equal(LocaleFormats("sr-ME").list(["a", "b"]), "a i b")


def test_strict_unicode_ext_validation_and_numsys_aware_symbols() raises:
    # RFC 6067 key = [a-z0-9][a-z]: reject numeric second char
    assert_false(Bool(parse_maximized_tag("en-u-12")))
    assert_false(Bool(parse_maximized_tag("en-u-a1")))
    assert_false(Bool(parse_maximized_tag("en-u-ca-gregory-12")))
    assert_true(Bool(parse_maximized_tag("en-u-1a")))

    # Multi-subtag `-u-nu-*` sequence is ignored (valid syntax, no numsys override)
    assert_true(Bool(parse_maximized_tag("ar-EG-u-nu-latn-foobar")))
    assert_equal(numsys_of("ar-EG-u-nu-latn-foobar"), "")
    assert_equal(LocaleFormats("ar-EG-u-nu-latn-foobar").integer(1_234), "١٬٢٣٤")
    assert_equal(numsys_of("en-u-nu-latn-foobar-nu-thai"), "")
    assert_equal(numsys_of("en-u-nu-thai-t-en"), "thai")

    # Numbering-system-aware symbols when `-u-nu-arab` / `-u-nu-arabext` overrides default
    var en_arab = LocaleFormats("en-u-nu-arab")
    assert_equal(en_arab.decimal(-1_234.5, 2), "\u061C-١٬٢٣٤٫٥")
    assert_true(en_arab.decimal_symbols() == DecimalSymbols.new(0x066B, 0x066C))
    assert_equal(LocaleFormats("de-u-nu-arab").decimal(-1_234.5, 2), "\u061C-١٬٢٣٤٫٥")
    assert_equal(LocaleFormats("en-u-nu-arabext").decimal(-1_234.5, 2), "\u200E-\u200E۱٬۲۳۴٫۵")
    # Preserves locale-specific `fa` and `de` symbols when explicit numsys matches locale default
    assert_equal(LocaleFormats("fa-u-nu-arabext").decimal(-1_234.5, 2), "\u200E\u2212۱٬۲۳۴٫۵")
    assert_equal(LocaleFormats("fa-u-nu-latn").decimal(-1_234.5, 2), "\u200E\u22121,234.5")
    assert_equal(LocaleFormats("de-u-nu-latn").decimal(-1_234.5, 2), "-1.234,5")


def test_cardinal_plurals_cover_cldr_families_and_huge_decimals() raises:
    # nb / nn inherit from no (n = 1)
    check_card("nb", "1", PLURAL_ONE)
    check_card("nb", "1.0", PLURAL_ONE)
    check_card("nb", "2", PLURAL_OTHER)
    check_card("nn", "1", PLURAL_ONE)
    check_card("nn", "0", PLURAL_OTHER)
    # pt-PT vs pt (pt-BR)
    check_card("pt-BR", "0", PLURAL_ONE)
    check_card("pt-BR", "1", PLURAL_ONE)
    check_card("pt-BR", "1.5", PLURAL_ONE)
    check_card("pt-BR", "1000000", PLURAL_MANY)
    check_card("pt-PT", "0", PLURAL_OTHER)
    check_card("pt-PT", "1", PLURAL_ONE)
    check_card("pt-PT", "1.0", PLURAL_OTHER)
    check_card("pt-PT", "1000000", PLURAL_MANY)
    check_card("pt-AO", "0", PLURAL_OTHER)
    # es, it, ca
    check_card("es", "1", PLURAL_ONE)
    check_card("es", "1.0", PLURAL_ONE)
    check_card("es", "1.5", PLURAL_OTHER)
    check_card("es", "1000000", PLURAL_MANY)
    check_card("es", "1000000.0", PLURAL_OTHER)
    check_card("it", "1", PLURAL_ONE)
    check_card("it", "1.0", PLURAL_OTHER)
    check_card("it", "2000000", PLURAL_MANY)
    # cs / sk
    check_card("cs", "1", PLURAL_ONE)
    check_card("cs", "2", PLURAL_FEW)
    check_card("cs", "5", PLURAL_OTHER)
    check_card("cs", "1.5", PLURAL_MANY)
    # cy (all 6 forms)
    check_card("cy", "0", PLURAL_ZERO)
    check_card("cy", "1", PLURAL_ONE)
    check_card("cy", "2", PLURAL_TWO)
    check_card("cy", "3", PLURAL_FEW)
    check_card("cy", "6", PLURAL_MANY)
    check_card("cy", "4", PLURAL_OTHER)
    # ga
    check_card("ga", "1", PLURAL_ONE)
    check_card("ga", "2", PLURAL_TWO)
    check_card("ga", "3", PLURAL_FEW)
    check_card("ga", "7", PLURAL_MANY)
    check_card("ga", "11", PLURAL_OTHER)
    # he
    check_card("he", "1", PLURAL_ONE)
    check_card("he", "0.5", PLURAL_ONE)
    check_card("he", "0.0", PLURAL_ONE)
    check_card("he", "0", PLURAL_OTHER)
    check_card("he", "2", PLURAL_TWO)
    check_card("he", "3", PLURAL_OTHER)
    # lv
    check_card("lv", "0", PLURAL_ZERO)
    check_card("lv", "10", PLURAL_ZERO)
    check_card("lv", "11", PLURAL_ZERO)
    check_card("lv", "0.11", PLURAL_ZERO)
    check_card("lv", "1", PLURAL_ONE)
    check_card("lv", "21", PLURAL_ONE)
    check_card("lv", "0.1", PLURAL_ONE)
    check_card("lv", "0.01", PLURAL_ONE)
    check_card("lv", "2", PLURAL_OTHER)
    # mt
    check_card("mt", "1", PLURAL_ONE)
    check_card("mt", "2", PLURAL_TWO)
    check_card("mt", "0", PLURAL_FEW)
    check_card("mt", "3", PLURAL_FEW)
    check_card("mt", "11", PLURAL_MANY)
    check_card("mt", "20", PLURAL_OTHER)
    # ro
    check_card("ro", "1", PLURAL_ONE)
    check_card("ro", "0", PLURAL_FEW)
    check_card("ro", "1.5", PLURAL_FEW)
    check_card("ro", "19", PLURAL_FEW)
    check_card("ro", "20", PLURAL_OTHER)
    check_card("ro", "101", PLURAL_FEW)
    # sl
    check_card("sl", "1", PLURAL_ONE)
    check_card("sl", "101", PLURAL_ONE)
    check_card("sl", "2", PLURAL_TWO)
    check_card("sl", "3", PLURAL_FEW)
    check_card("sl", "1.5", PLURAL_FEW)
    check_card("sl", "5", PLURAL_OTHER)
    # br
    check_card("br", "1", PLURAL_ONE)
    check_card("br", "71", PLURAL_OTHER)
    check_card("br", "2", PLURAL_TWO)
    check_card("br", "72", PLURAL_OTHER)
    check_card("br", "9", PLURAL_FEW)
    check_card("br", "19", PLURAL_OTHER)
    check_card("br", "1000000", PLURAL_MANY)
    check_card("br", "1000000.5", PLURAL_OTHER)
    # East Asian invariant
    check_card("ja", "1", PLURAL_OTHER)
    check_card("zh", "1", PLURAL_OTHER)
    check_card("ko", "1", PLURAL_OTHER)
    # da
    check_card("da", "1", PLURAL_ONE)
    check_card("da", "0.1", PLURAL_ONE)
    check_card("da", "1.5", PLURAL_ONE)
    check_card("da", "2.1", PLURAL_OTHER)
    # be (n operand: 1.0 -> One, 1.5 -> Other)
    check_card("be", "1.0", PLURAL_ONE)
    check_card("be", "1.5", PLURAL_OTHER)
    check_card("be", "2", PLURAL_FEW)
    check_card("be", "5", PLURAL_MANY)
    # Arbitrary-length 40+ digit integer & fraction decimals
    check_card("ru", "1234567890123456789012345678901234567821", PLURAL_ONE)
    check_card("ru", "1234567890123456789012345678901234567811", PLURAL_MANY)
    check_card("fr", "123456789012345678901234567890000000", PLURAL_MANY)
    check_card("fr", "123456789012345678901234567890000001", PLURAL_OTHER)
    check_card("hr", "0.000000000000000000000000000000000000021", PLURAL_ONE)
    check_card("hr", "0.000000000000000000000000000000000000011", PLURAL_OTHER)
    check_card("is", "0.00000000000000000000000000000000000002100", PLURAL_ONE)


def test_ordinal_plurals_cover_cldr_families() raises:
    check_ord("en", 1, PLURAL_ONE)
    check_ord("en", 2, PLURAL_TWO)
    check_ord("en", 3, PLURAL_FEW)
    check_ord("en", 11, PLURAL_OTHER)
    check_ord("en", 12, PLURAL_OTHER)
    check_ord("en", 13, PLURAL_OTHER)
    check_ord("en", 21, PLURAL_ONE)
    check_ord("fr", 1, PLURAL_ONE)
    check_ord("fr", 2, PLURAL_OTHER)
    check_ord("de", 1, PLURAL_OTHER)
    check_ord("ja", 1, PLURAL_OTHER)
    check_ord("sv", 1, PLURAL_ONE)
    check_ord("sv", 2, PLURAL_ONE)
    check_ord("sv", 11, PLURAL_OTHER)
    check_ord("sv", 22, PLURAL_ONE)
    check_ord("it", 8, PLURAL_MANY)
    check_ord("it", 11, PLURAL_MANY)
    check_ord("it", 80, PLURAL_MANY)
    check_ord("it", 800, PLURAL_MANY)
    check_ord("it", 1, PLURAL_OTHER)
    check_ord("cy", 0, PLURAL_ZERO)
    check_ord("cy", 7, PLURAL_ZERO)
    check_ord("cy", 1, PLURAL_ONE)
    check_ord("cy", 2, PLURAL_TWO)
    check_ord("cy", 3, PLURAL_FEW)
    check_ord("cy", 5, PLURAL_MANY)
    check_ord("cy", 10, PLURAL_OTHER)
    check_ord("hi", 1, PLURAL_ONE)
    check_ord("hi", 2, PLURAL_TWO)
    check_ord("hi", 4, PLURAL_FEW)
    check_ord("hi", 6, PLURAL_MANY)
    check_ord("hi", 5, PLURAL_OTHER)
    check_ord("uk", 3, PLURAL_FEW)
    check_ord("uk", 13, PLURAL_OTHER)
    check_ord("uk", 23, PLURAL_FEW)
    check_ord("ca", 1, PLURAL_ONE)
    check_ord("ca", 2, PLURAL_TWO)
    check_ord("ca", 3, PLURAL_ONE)
    check_ord("ca", 4, PLURAL_FEW)
    check_ord("ca", 5, PLURAL_OTHER)
    check_ord("hu", 1, PLURAL_ONE)
    check_ord("hu", 5, PLURAL_ONE)
    check_ord("hu", 2, PLURAL_OTHER)


def test_decimal_formatting_respects_grouping_min_affixes_and_numsys() raises:
    # Indic secondary grouping (3, 2)
    var hi = LocaleFormats("hi")
    assert_equal(hi.integer(1_234_567), "12,34,567")
    assert_equal(hi.integer(1_234), "1,234")

    # Spanish minimum grouping digits = 2 vs Mexican Spanish (es-419) = 1
    var es = LocaleFormats("es")
    assert_equal(es.integer(1_234), "1234")
    assert_equal(es.integer(12_345), "12.345")
    var es_mx = LocaleFormats("es-MX")
    assert_equal(es_mx.integer(1_234), "1,234")
    assert_equal(es_mx.decimal(12.5, 2), "12.5")

    # French NNBSP grouping & Swiss German apostrophe
    assert_equal(LocaleFormats("fr-FR").integer(1_234_567), "1 234 567")
    assert_equal(LocaleFormats("de-CH").integer(1_234_567), "1'234'567")

    # True minus sign U+2212 in Swedish & Finnish
    assert_equal(LocaleFormats("sv").integer(-1_234), "−1 234")
    assert_equal(LocaleFormats("fi").integer(-42), "−42")

    # Arabic Egypt native Arabic-Indic digits + ALM minus prefix + Arabic separators
    var ar_eg = LocaleFormats("ar-EG")
    assert_equal(ar_eg.integer(1_234), "١٬٢٣٤")
    assert_equal(ar_eg.decimal(-1.5, 2), "؜-١٫٥")
    # Explicit -u-nu-latn override
    var ar_eg_latn = LocaleFormats("ar-EG-u-nu-latn")
    assert_equal(ar_eg_latn.integer(1_234), "1,234")
    assert_equal(ar_eg_latn.integer(-5), "‎-5")

    # Explicit -u-nu-thai and non-contiguous -u-nu-hanidec
    assert_equal(LocaleFormats("en-u-nu-thai").integer(1_029), "๑,๐๒๙")
    assert_equal(LocaleFormats("zh-u-nu-hanidec").integer(1_029), "一,〇二九")
    # Unknown numbering system falls back to locale default
    assert_equal(LocaleFormats("en-u-nu-wxyz").integer(1_234), "1,234")


def test_list_formatting_covers_locales_suffixes_and_phonetic_rules() raises:
    # US vs GB (Oxford comma)
    assert_equal(LocaleFormats("en-US").list(["a", "b", "c"]), "a, b, and c")
    assert_equal(LocaleFormats("en-GB").list(["a", "b", "c"]), "a, b and c")
    assert_equal(LocaleFormats("en-GB").list_or(["a", "b", "c"]), "a, b or c")

    # CJK, Arabic, Russian, French, Japanese
    assert_equal(LocaleFormats("ja").list(["a", "b", "c"]), "a、b、c")
    assert_equal(LocaleFormats("ja").list_or(["a", "b"]), "aまたはb")
    assert_equal(LocaleFormats("ja").list_or(["a", "b", "c"]), "a、b、またはc")
    assert_equal(LocaleFormats("zh-CN").list(["a", "b", "c"]), "a、b和c")
    assert_equal(LocaleFormats("zh-HK").list(["a", "b", "c"]), "a、b及c")
    assert_equal(LocaleFormats("fr").list(["a", "b", "c"]), "a, b et c")
    assert_equal(LocaleFormats("ru").list(["a", "b", "c"]), "a, b и c")

    # Spanish y -> e phonetic rule (and hia/hie diphthong exclusion)
    var es = LocaleFormats("es")
    assert_equal(es.list(["a", "b"]), "a y b")
    assert_equal(es.list(["a", "isla"]), "a e isla")
    assert_equal(es.list(["a", "Isla"]), "a e Isla")
    assert_equal(es.list(["a", "historia"]), "a e historia")
    assert_equal(es.list(["a", "hielo"]), "a y hielo")
    assert_equal(es.list(["a", "hiato"]), "a y hiato")
    assert_equal(es.list(["a", "hi"]), "a e hi")
    assert_equal(es.list(["a", "b", "iglesia"]), "a, b e iglesia")
    # Regional Spanish inherits Spanish phonetic rule
    assert_equal(LocaleFormats("es-MX").list(["a", "isla"]), "a e isla")

    # Spanish o -> u phonetic rule
    assert_equal(es.list_or(["a", "b"]), "a o b")
    assert_equal(es.list_or(["a", "oso"]), "a u oso")
    assert_equal(es.list_or(["a", "hora"]), "a u hora")
    assert_equal(es.list_or(["a", "8"]), "a u 8")
    assert_equal(es.list_or(["a", "80"]), "a u 80")
    assert_equal(es.list_or(["a", "11"]), "a u 11")
    assert_equal(es.list_or(["a", "11,5"]), "a u 11,5")
    assert_equal(es.list_or(["a", "11.000"]), "a u 11.000")
    assert_equal(es.list_or(["a", "11000"]), "a u 11000")
    assert_equal(es.list_or(["a", "110"]), "a o 110")
    assert_equal(es.list_or(["a", "1100"]), "a o 1100")
    assert_equal(es.list_or(["a", "11.5"]), "a o 11.5")

    # Hebrew non-breaking hyphen U+2011 before non-Hebrew script
    var he = LocaleFormats("he")
    assert_equal(he.list(["א", "שלום"]), "א ושלום")
    assert_equal(he.list(["א", "hello"]), "א ו‑hello")
    assert_equal(he.list(["א", "123"]), "א ו‑123")

    # Trailing suffix patterns (mi, mn, ti)
    assert_equal(LocaleFormats("mi").list_or(["a", "b"]), "a, b rānei")
    assert_equal(LocaleFormats("mn").list_or(["a", "b"]), "a эсвэл b")
    assert_equal(LocaleFormats("mn").list_or(["a", "b", "c"]), "a, b, c зэргийн аль нэг")
    assert_equal(LocaleFormats("ti").list(["a", "b"]), "aን bን")

    # Root table consistency

    # Root table consistency
    var und = Resolved.for_locale(locale_und())
    assert_equal(und.list_and(["a", "b"]), Resolved.root().list_and(["a", "b"]))



def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
