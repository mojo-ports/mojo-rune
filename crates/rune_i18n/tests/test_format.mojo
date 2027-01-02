# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline tests of format.rs (10 of 11), ported as-is.

Port notes: `PluralCategory` is the integer `PLURAL_*` constants. `LocaleFormats::list(&["a"])` takes a
`List[String]`. `decimal(NaN)` raises here (upstream returns `"NaN"`), so that assertion checks the
raise. `DecimalSymbols::new('.', Some(','))` is `DecimalSymbols.new(46, 44)` (code points). Not ported:
`locale_formats_is_send_sync_and_debug` (no `Send`/`Sync`/`Debug` in Mojo). In
`i18n_locale_accessors_track_active_locale_changes` the `tracked_reads` closure is `st.begin()` and
`st.end_frame_into(reads)`, and every `I18n` read takes the explicit `TrackedState`.
"""

from std.testing import assert_equal, assert_true, TestSuite
from rune_core.hour_cycle import HourCycle
from rune_core.locale import DateFieldFormat, DateOrder, DecimalSymbols, Weekday
from rune_core.tracked.mod import Reads, TrackedState
from rune_i18n.catalog.mod import Catalog, LocaleInfo
from rune_i18n.catalog.spans import Messages
from rune_i18n.decimal import Decimal
from rune_i18n.i18n import I18n
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.mod import (
    PLURAL_FEW,
    PLURAL_MANY,
    PLURAL_ONE,
    PLURAL_OTHER,
    PLURAL_TWO,
    PLURAL_ZERO,
)

comptime I64_MIN = -9223372036854775807 - 1
comptime I64_MAX = 9223372036854775807


def dec(s: String) raises -> Decimal:
    return Decimal.try_from_str(s)


def abs_u64(n: Int) -> UInt64:
    return UInt64(n) if n >= 0 else UInt64(-(n + 1)) + 1


def test_plurals_follow_cldr_categories_across_languages() raises:
    var en = LocaleFormats("en-US")
    assert_equal(en.plural(0), PLURAL_OTHER)
    assert_equal(en.plural(1), PLURAL_ONE)
    assert_equal(en.plural(2), PLURAL_OTHER)

    var pl = LocaleFormats("pl")
    assert_equal(pl.plural(1), PLURAL_ONE)
    assert_equal(pl.plural(2), PLURAL_FEW)
    assert_equal(pl.plural(5), PLURAL_MANY)
    assert_equal(pl.plural(22), PLURAL_FEW)

    var ru = LocaleFormats("ru")
    assert_equal(ru.plural(1), PLURAL_ONE)
    assert_equal(ru.plural(3), PLURAL_FEW)
    assert_equal(ru.plural(5), PLURAL_MANY)
    assert_equal(ru.plural(11), PLURAL_MANY)
    assert_equal(ru.plural(21), PLURAL_ONE)

    var ar = LocaleFormats("ar")
    assert_equal(ar.plural(0), PLURAL_ZERO)
    assert_equal(ar.plural(1), PLURAL_ONE)
    assert_equal(ar.plural(2), PLURAL_TWO)
    assert_equal(ar.plural(3), PLURAL_FEW)
    assert_equal(ar.plural(11), PLURAL_MANY)
    assert_equal(ar.plural(100), PLURAL_OTHER)


def test_integer_and_decimal_respect_locale_separators_and_rounding() raises:
    var en = LocaleFormats("en-US")
    assert_equal(en.integer(0), "0")
    assert_equal(en.integer(1234567), "1,234,567")
    assert_equal(en.integer(-42000), "-42,000")
    assert_equal(en.decimal(1234.5, 2), "1,234.5")
    assert_equal(en.decimal(1.235, 2), "1.24")
    assert_equal(en.decimal(2.0, 3), "2")
    var raised = False
    try:
        _ = en.decimal(Float64.max_finite * 2.0, 2)
    except:
        raised = True
    assert_true(raised)

    var de = LocaleFormats("de-DE")
    assert_equal(de.integer(1234567), "1.234.567")
    assert_equal(de.decimal(1234.5, 2), "1.234,5")
    assert_equal(de.decimal(1.235, 2), "1,24")


def test_conjunction_and_disjunction_lists_handle_all_lengths() raises:
    var en = LocaleFormats("en-US")
    assert_equal(en.list(List[String]()), "")
    assert_equal(en.list(["a"]), "a")
    assert_equal(en.list(["a", "b"]), "a and b")
    assert_equal(en.list(["a", "b", "c"]), "a, b, and c")
    assert_equal(en.list(["x", "y"]), "x and y")

    assert_equal(en.list_or(List[String]()), "")
    assert_equal(en.list_or(["a"]), "a")
    assert_equal(en.list_or(["a", "b"]), "a or b")
    assert_equal(en.list_or(["a", "b", "c"]), "a, b, or c")
    assert_equal(en.list_or(["x", "y"]), "x or y")

    var de = LocaleFormats("de-DE")
    assert_equal(de.list(["a", "b", "c"]), "a, b und c")
    assert_equal(de.list_or(["a", "b", "c"]), "a, b oder c")


def test_invalid_and_empty_tags_fall_back_to_root_locale() raises:
    var root = LocaleFormats("und")
    var tags = ["", "not_a_valid_locale!!!", "123-???"]
    for tag in tags:
        var formats = LocaleFormats(tag)
        assert_equal(formats.plural(1), root.plural(1))
        assert_equal(formats.plural(2), root.plural(2))
        assert_equal(formats.integer(1234), root.integer(1234))
        assert_equal(formats.decimal(1234.5, 2), root.decimal(1234.5, 2))
        assert_equal(formats.list(["a", "b", "c"]), root.list(["a", "b", "c"]))
        assert_equal(formats.list_or(["a", "b", "c"]), root.list_or(["a", "b", "c"]))


def test_signed_plurals_handle_negatives_and_i64_bounds_without_overflow() raises:
    var en = LocaleFormats("en-US")
    assert_equal(en.plural_i64(-1), PLURAL_ONE)
    assert_equal(en.plural_i64(0), PLURAL_OTHER)
    assert_equal(en.plural_i64(1), PLURAL_ONE)
    assert_equal(en.plural_i64(-2), PLURAL_OTHER)
    assert_equal(en.plural_i64(I64_MIN), PLURAL_OTHER)
    assert_equal(en.plural_i64(I64_MAX), PLURAL_OTHER)

    var fr = LocaleFormats("fr")
    assert_equal(fr.plural_i64(-1), PLURAL_ONE)
    assert_equal(fr.plural_i64(0), PLURAL_ONE)
    assert_equal(fr.plural_i64(1), PLURAL_ONE)
    assert_equal(fr.plural_i64(-2), PLURAL_OTHER)
    assert_equal(fr.plural_i64(-1000000), PLURAL_MANY)
    assert_equal(fr.plural_i64(I64_MIN), PLURAL_OTHER)

    var ru = LocaleFormats("ru")
    assert_equal(ru.plural_i64(-1), PLURAL_ONE)
    assert_equal(ru.plural_i64(-2), PLURAL_FEW)
    assert_equal(ru.plural_i64(-5), PLURAL_MANY)
    assert_equal(ru.plural_i64(-11), PLURAL_MANY)
    assert_equal(ru.plural_i64(-21), PLURAL_ONE)
    # |i64::MIN| = 9_223_372_036_854_775_808 (ends in 8 -> Many)
    assert_equal(ru.plural_i64(I64_MIN), PLURAL_MANY)
    assert_equal(ru.plural_i64(I64_MIN + 1), PLURAL_MANY)
    assert_equal(ru.plural_i64(I64_MAX), PLURAL_MANY)

    var pl = LocaleFormats("pl")
    assert_equal(pl.plural_i64(-1), PLURAL_ONE)
    assert_equal(pl.plural_i64(-2), PLURAL_FEW)
    assert_equal(pl.plural_i64(-5), PLURAL_MANY)
    assert_equal(pl.plural_i64(-22), PLURAL_FEW)
    assert_equal(pl.plural_i64(I64_MIN), PLURAL_MANY)

    var ar = LocaleFormats("ar")
    assert_equal(ar.plural_i64(0), PLURAL_ZERO)
    assert_equal(ar.plural_i64(-1), PLURAL_ONE)
    assert_equal(ar.plural_i64(-2), PLURAL_TWO)
    assert_equal(ar.plural_i64(-3), PLURAL_FEW)
    assert_equal(ar.plural_i64(-11), PLURAL_MANY)
    assert_equal(ar.plural_i64(-100), PLURAL_OTHER)
    # |i64::MIN| % 100 == 8 -> Few; i64::MAX % 100 == 7 -> Few
    assert_equal(ar.plural_i64(I64_MIN), PLURAL_FEW)
    assert_equal(ar.plural_i64(I64_MAX), PLURAL_FEW)

    var all = [en.copy(), fr.copy(), ru.copy(), pl.copy(), ar.copy()]
    var ns = [I64_MIN, I64_MIN + 1, -1000000, -21, -11, -5, -2, -1, 0, 1, 2, 5, 11, 21, I64_MAX]
    for formats in all:
        for n in ns:
            assert_equal(formats.plural_i64(n), formats.plural(abs_u64(n)))
            var d = Decimal.from_int(n)
            assert_equal(formats.plural_i64(n), formats.plural_decimal(d))


def test_decimal_plurals_respect_cldr_v_f_t_operands() raises:
    # English: one = i = 1 and v = 0
    var en = LocaleFormats("en-US")
    assert_equal(en.plural_decimal(dec("1")), PLURAL_ONE)
    assert_equal(en.plural_decimal(dec("1.0")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("1.00")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("-1")), PLURAL_ONE)
    assert_equal(en.plural_decimal(dec("-1.0")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("1.5")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("-1.5")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("0")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("0.0")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("-0")), PLURAL_OTHER)
    assert_equal(en.plural_decimal(dec("-0.0")), PLURAL_OTHER)

    # French: one = i = 0, 1 (regardless of v); many requires v = 0 on 1_000_000
    var fr = LocaleFormats("fr")
    assert_equal(fr.plural_decimal(dec("0")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("0.0")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("0.5")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("1")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("1.0")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("1.5")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("-1")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("-1.5")), PLURAL_ONE)
    assert_equal(fr.plural_decimal(dec("2")), PLURAL_OTHER)
    assert_equal(fr.plural_decimal(dec("2.0")), PLURAL_OTHER)
    assert_equal(fr.plural_decimal(dec("1000000")), PLURAL_MANY)
    assert_equal(fr.plural_decimal(dec("1000000.0")), PLURAL_OTHER)

    # Russian: one/few/many all require v = 0; any visible fraction digit -> Other
    var ru = LocaleFormats("ru")
    assert_equal(ru.plural_decimal(dec("1")), PLURAL_ONE)
    assert_equal(ru.plural_decimal(dec("1.0")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("1.5")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("-1")), PLURAL_ONE)
    assert_equal(ru.plural_decimal(dec("-1.0")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("2")), PLURAL_FEW)
    assert_equal(ru.plural_decimal(dec("2.0")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("5")), PLURAL_MANY)
    assert_equal(ru.plural_decimal(dec("5.0")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("0")), PLURAL_MANY)
    assert_equal(ru.plural_decimal(dec("0.0")), PLURAL_OTHER)
    assert_equal(ru.plural_decimal(dec("21")), PLURAL_ONE)
    assert_equal(ru.plural_decimal(dec("21.0")), PLURAL_OTHER)

    # Arabic: rules use operand n (trailing zeros do not change n, non-zero fractions -> Other)
    var ar = LocaleFormats("ar")
    assert_equal(ar.plural_decimal(dec("0")), PLURAL_ZERO)
    assert_equal(ar.plural_decimal(dec("0.0")), PLURAL_ZERO)
    assert_equal(ar.plural_decimal(dec("1")), PLURAL_ONE)
    assert_equal(ar.plural_decimal(dec("1.0")), PLURAL_ONE)
    assert_equal(ar.plural_decimal(dec("-1.0")), PLURAL_ONE)
    assert_equal(ar.plural_decimal(dec("1.5")), PLURAL_OTHER)
    assert_equal(ar.plural_decimal(dec("2")), PLURAL_TWO)
    assert_equal(ar.plural_decimal(dec("2.0")), PLURAL_TWO)
    assert_equal(ar.plural_decimal(dec("2.5")), PLURAL_OTHER)
    assert_equal(ar.plural_decimal(dec("3")), PLURAL_FEW)
    assert_equal(ar.plural_decimal(dec("3.0")), PLURAL_FEW)
    assert_equal(ar.plural_decimal(dec("3.5")), PLURAL_OTHER)
    assert_equal(ar.plural_decimal(dec("11")), PLURAL_MANY)
    assert_equal(ar.plural_decimal(dec("11.0")), PLURAL_MANY)
    assert_equal(ar.plural_decimal(dec("11.5")), PLURAL_OTHER)
    assert_equal(ar.plural_decimal(dec("100")), PLURAL_OTHER)
    assert_equal(ar.plural_decimal(dec("100.0")), PLURAL_OTHER)

    # Croatian: f operand (visible fraction digits WITH trailing zeros)
    var hr = LocaleFormats("hr")
    assert_equal(hr.plural_decimal(dec("0.1")), PLURAL_ONE)
    assert_equal(hr.plural_decimal(dec("0.10")), PLURAL_OTHER)
    assert_equal(hr.plural_decimal(dec("0.2")), PLURAL_FEW)
    assert_equal(hr.plural_decimal(dec("0.20")), PLURAL_OTHER)
    assert_equal(hr.plural_decimal(dec("0.11")), PLURAL_OTHER)
    assert_equal(hr.plural_decimal(dec("0.21")), PLURAL_ONE)
    assert_equal(hr.plural_decimal(dec("1.0")), PLURAL_OTHER)

    # Icelandic: t operand (visible fraction digits WITHOUT trailing zeros)
    var is_ = LocaleFormats("is")
    assert_equal(is_.plural_decimal(dec("1.0")), PLURAL_ONE)
    assert_equal(is_.plural_decimal(dec("0.1")), PLURAL_ONE)
    assert_equal(is_.plural_decimal(dec("0.10")), PLURAL_ONE)
    assert_equal(is_.plural_decimal(dec("0.2")), PLURAL_OTHER)
    assert_equal(is_.plural_decimal(dec("0.11")), PLURAL_OTHER)
    assert_equal(is_.plural_decimal(dec("0.21")), PLURAL_ONE)

    # Lithuanian: many = f != 0
    var lt = LocaleFormats("lt")
    assert_equal(lt.plural_decimal(dec("1")), PLURAL_ONE)
    assert_equal(lt.plural_decimal(dec("1.0")), PLURAL_ONE)
    assert_equal(lt.plural_decimal(dec("1.5")), PLURAL_MANY)


def test_format_decimal_preserves_trailing_zeros_and_locale_separators() raises:
    var en = LocaleFormats("en-US")
    assert_equal(en.format_decimal(dec("1234.50")), "1,234.50")
    assert_equal(en.format_decimal(dec("1.0")), "1.0")
    assert_equal(en.format_decimal(dec("-1.50")), "-1.50")

    var de = LocaleFormats("de-DE")
    assert_equal(de.format_decimal(dec("1234.50")), "1.234,50")
    assert_equal(de.format_decimal(dec("1.0")), "1,0")
    assert_equal(de.format_decimal(dec("-1.50")), "-1,50")

    var root = LocaleFormats("und")
    var invalid = LocaleFormats("not_a_valid_locale!!!")
    assert_equal(invalid.plural_i64(-1), root.plural_i64(-1))
    assert_equal(invalid.plural_decimal(dec("1.0")), root.plural_decimal(dec("1.0")))
    assert_equal(invalid.format_decimal(dec("1234.50")), root.format_decimal(dec("1234.50")))


def test_locale_formats_exposes_decimal_date_hour_cycle_and_first_day() raises:
    var us = LocaleFormats("en-US")
    assert_true(us.decimal_symbols() == DecimalSymbols.new(46, 44))
    assert_true(us.date_field_format() == DateFieldFormat.from_locale("en-US"))
    assert_true(us.date_field_format().order() == DateOrder.Mdy)
    assert_true(us.hour_cycle() == HourCycle.H12)
    assert_true(us.first_day_of_week() == Weekday.Sunday)

    var de = LocaleFormats("de-DE")
    assert_true(de.decimal_symbols() == DecimalSymbols.new(44, 46))
    assert_equal(de.date_field_format().format_ymd(2026, 3, 9), "09.03.2026")
    assert_true(de.hour_cycle() == HourCycle.H24)
    assert_true(de.first_day_of_week() == Weekday.Monday)

    var fr = LocaleFormats("fr-FR")
    assert_true(fr.decimal_symbols() == DecimalSymbols.new(44, 0x202F))
    assert_true(fr.hour_cycle() == HourCycle.H24)
    assert_true(fr.first_day_of_week() == Weekday.Monday)

    var ch = LocaleFormats("de-CH")
    assert_true(ch.decimal_symbols() == DecimalSymbols.new(46, 39))

    var overridden = LocaleFormats("en-US-u-hc-h23-fw-mon")
    assert_true(overridden.hour_cycle() == HourCycle.H24)
    assert_true(overridden.first_day_of_week() == Weekday.Monday)


def test_i18n_locale_accessors_track_active_locale_changes() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en-US", "en-US", "English (US)", False))
    locales.append(LocaleInfo.new("de-DE", "de-DE", "Deutsch", False))
    var messages = List[Messages]()
    messages.append(Messages.new("", List[UInt8]()))
    messages.append(Messages.new("", List[UInt8]()))
    var i18n = I18n(Catalog.new(List[String](), List[String](), List[List[Int]](), locales^, messages^))

    st.begin()
    var sym_us = i18n.decimal_symbols(st)
    var reads_us = Reads()
    st.end_frame_into(reads_us)
    assert_true(sym_us == DecimalSymbols.new(46, 44))
    assert_true(not reads_us.changed(st))
    assert_equal(i18n.date_field_format(st).format_ymd(2026, 3, 9), "3/9/2026")
    assert_true(i18n.hour_cycle(st) == HourCycle.H12)
    assert_true(i18n.first_day_of_week(st) == Weekday.Sunday)

    assert_true(i18n.set_locale(1, st))
    assert_true(reads_us.changed(st))
    assert_true(i18n.decimal_symbols(st) == DecimalSymbols.new(44, 46))
    assert_equal(i18n.date_field_format(st).format_ymd(2026, 3, 9), "09.03.2026")
    assert_true(i18n.hour_cycle(st) == HourCycle.H24)
    assert_true(i18n.first_day_of_week(st) == Weekday.Monday)


def test_underscore_and_whitespace_locale_tags_match_hyphenated_formats() raises:
    var de = LocaleFormats("de_DE")
    assert_equal(de.integer(1234567), "1.234.567")
    assert_true(de.decimal_symbols() == DecimalSymbols.new(44, 46))
    assert_equal(de.list(["a", "b", "c"]), "a, b und c")
    assert_equal(de.date_field_format().format_ymd(2026, 3, 9), "09.03.2026")
    assert_true(de.hour_cycle() == HourCycle.H24)
    assert_true(de.first_day_of_week() == Weekday.Monday)

    var fr = LocaleFormats("fr_FR")
    assert_true(fr.decimal_symbols() == DecimalSymbols.new(44, 0x202F))

    var ru = LocaleFormats("ru_RU")
    assert_equal(ru.plural(21), PLURAL_ONE)

    var overridden = LocaleFormats("en_US_u_hc_h23_fw_mon")
    assert_true(overridden.hour_cycle() == HourCycle.H24)
    assert_true(overridden.first_day_of_week() == Weekday.Monday)

    var padded = LocaleFormats("  de_CH\t\n")
    assert_true(padded.decimal_symbols() == DecimalSymbols.new(46, 39))
    assert_equal(padded.integer(1234567), "1'234'567")

    var root = LocaleFormats("und")
    var blank = LocaleFormats("   ")
    assert_equal(blank.integer(1234), root.integer(1234))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
