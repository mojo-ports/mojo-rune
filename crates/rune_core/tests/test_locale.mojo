# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/locale_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.locale import *


def wd(locale: String, expect: Weekday) raises:
    assert_true(Weekday.first_day_from_locale(locale) == expect, locale)


def tw(locale: String, expect: Weekday) raises:
    var r = Weekday.try_first_day_from_locale(locale)
    assert_true(Bool(r), locale)
    assert_true(r.value() == expect, locale)


def ymd(y: Int, m: Int, d: Int) -> Ymd:
    return Ymd(Int32(y), UInt8(m), UInt8(d))


def parse_is(f: DateFieldFormat, raw: String, y: Int, m: Int, d: Int) raises:
    var r = f.parse_ymd(raw)
    assert_true(Bool(r), raw)
    assert_true(r.value() == ymd(y, m, d), raw)


def parse_none(f: DateFieldFormat, raw: String) raises:
    assert_true(not f.parse_ymd(raw), raw)


def test_weekday_first_day_from_locale() raises:
    tw("en-US-u-fw-mon", Weekday.Monday)
    tw("de-DE-u-fw-sun", Weekday.Sunday)
    tw("fr-FR-u-fw-fri", Weekday.Friday)
    tw("ja-JP-u-fw-sat", Weekday.Saturday)
    tw("en-GB-u-fw-wed", Weekday.Wednesday)
    wd("en-US", Weekday.Sunday)
    wd("en_US.UTF-8", Weekday.Sunday)
    wd("ja-JP", Weekday.Sunday)
    wd("he-IL", Weekday.Sunday)
    wd("pt-BR", Weekday.Sunday)
    wd("pt-PT", Weekday.Sunday)
    wd("en-GB", Weekday.Monday)
    wd("de-DE", Weekday.Monday)
    wd("de_DE@euro", Weekday.Monday)
    wd("fr-FR", Weekday.Monday)
    wd("sv-SE", Weekday.Monday)
    wd("nl-NL", Weekday.Monday)
    wd("en-NZ", Weekday.Monday)
    wd("en-AU", Weekday.Monday)
    wd("ar-AE", Weekday.Monday)
    wd("is-IS", Weekday.Sunday)
    wd("ar-EG", Weekday.Saturday)
    wd("fa-IR", Weekday.Saturday)
    wd("dv-MV", Weekday.Friday)
    var bad: List[String] = ["", "C", "POSIX", "C.UTF-8", "und", "not_valid!!!"]
    for i in range(len(bad)):
        assert_true(not Weekday.try_first_day_from_locale(bad[i]), bad[i])
        wd(bad[i], Weekday.Sunday)


def test_weekday_basics() raises:
    assert_equal(Int(Weekday.Saturday.num_days_from_sunday()), 6)
    assert_equal(Int(Weekday.Sunday.num_days_from_monday()), 6)
    assert_equal(Int(Weekday.Monday.num_days_from_monday()), 0)
    assert_true(Weekday.Saturday.next() == Weekday.Sunday)
    assert_true(Weekday.Sunday.prev() == Weekday.Saturday)
    assert_true(Weekday.from_sunday_index(9) == Weekday.Tuesday)
    assert_equal(Weekday.Thursday.short_name(), "Th")
    assert_equal(Weekday.Thursday.full_name(), "Thursday")


def test_date_sep_truncates_on_char_boundaries() raises:
    assert_true(DateSep.EMPTY().is_empty())
    assert_equal(DateSep.new(". ").as_str(), ". ")
    assert_equal(DateSep.new("年").as_str(), "年")
    var long = DateSep.new("年月日年月日年")
    assert_equal(long.as_str(), "年月日年月")
    assert_equal(long.len(), 15)


def test_date_field_format_matches_cldr() raises:
    var tags: List[String] = ["cs-CZ", "de-DE", "de_DE.UTF-8@euro", "en-GB", "en-US", "en", "hu-HU", "nl-NL", "ko-KR", "hr-HR", "ja-JP", "zh-CN", "sv-SE", "fr-CA", "", "C", "iso"]
    var exp: List[String] = ["9. 3. 2026", "09.03.2026", "09.03.2026", "09/03/2026", "3/9/2026", "3/9/2026", "2026. 03. 09.", "9-3-2026", "2026. 3. 9.", "09. 03. 2026.", "2026/03/09", "2026/3/9", "2026-03-09", "2026-03-09", "2026-03-09", "2026-03-09", "2026-03-09"]
    var ord: List[DateOrder] = [DateOrder.Dmy, DateOrder.Dmy, DateOrder.Dmy, DateOrder.Dmy, DateOrder.Mdy, DateOrder.Mdy, DateOrder.Ymd, DateOrder.Dmy, DateOrder.Ymd, DateOrder.Dmy, DateOrder.Ymd, DateOrder.Ymd, DateOrder.Ymd, DateOrder.Ymd, DateOrder.Ymd, DateOrder.Ymd, DateOrder.Ymd]
    for i in range(len(tags)):
        var fmt = DateFieldFormat.from_locale(tags[i])
        assert_true(fmt.order() == ord[i], tags[i])
        assert_true(DateOrder.from_locale(tags[i]) == ord[i], tags[i])
        assert_equal(fmt.format_ymd(2026, 3, 9), exp[i], tags[i])
        parse_is(fmt, exp[i], 2026, 3, 9)
        parse_is(fmt, "2026-03-09", 2026, 3, 9)


def test_date_field_format_resolves_un_m49_numeric_regions() raises:
    var es = DateFieldFormat.from_locale("es")
    var es_tags: List[String] = ["es-419", "es_419", "ES-419", "es-Latn-419", "es-419-u-ca-gregory", "es_419.UTF-8"]
    for i in range(len(es_tags)):
        var r = DateFieldFormat.try_from_locale(es_tags[i])
        assert_true(Bool(r), es_tags[i])
        var fmt = r.take()
        assert_true(fmt == es, es_tags[i])
        assert_true(fmt.order() == DateOrder.Dmy)
        assert_equal(fmt.format_ymd(2026, 12, 19), "19/12/2026")
        assert_equal(fmt.format_ymd(2026, 3, 9), "9/3/2026")
        parse_is(fmt, "19/12/2026", 2026, 12, 19)
    var en_gb = DateFieldFormat.from_locale("en-GB")
    var gb_tags: List[String] = ["en-001", "en-150", "en_001", "en-Latn-001", "EN-150-u-hc-h23"]
    for i in range(len(gb_tags)):
        var fmt = DateFieldFormat.try_from_locale(gb_tags[i]).value().copy()
        assert_true(fmt == en_gb, gb_tags[i])
        assert_equal(fmt.format_ymd(2026, 3, 9), "09/03/2026")
        assert_equal(fmt.format_ymd(2026, 12, 19), "19/12/2026")
    assert_true(DateFieldFormat.try_from_locale("ar-001").value() == DateFieldFormat.try_from_locale("ar").value())
    assert_true(DateFieldFormat.try_from_locale("fr-150").value() == DateFieldFormat.try_from_locale("fr").value())
    assert_true(DateFieldFormat.try_from_locale("pt-419").value() == DateFieldFormat.try_from_locale("pt").value())
    assert_equal(DateFieldFormat.from_locale("es-ES").format_ymd(2026, 3, 9), "9/3/2026")
    assert_equal(DateFieldFormat.from_locale("es-CO").format_ymd(2026, 3, 9), "09/03/2026")
    assert_equal(DateFieldFormat.from_locale("es-MX").format_ymd(2026, 3, 9), "09/03/2026")
    assert_equal(DateFieldFormat.from_locale("es-US").format_ymd(2026, 3, 9), "3/9/2026")
    assert_equal(DateFieldFormat.from_locale("pt-PT").format_ymd(2026, 3, 9), "09/03/2026")
    assert_equal(DateFieldFormat.from_locale("en").format_ymd(2026, 3, 9), "3/9/2026")
    var none_tags: List[String] = ["und", "und-001", "und-419", "xx-419"]
    for i in range(len(none_tags)):
        assert_true(not DateFieldFormat.try_from_locale(none_tags[i]), none_tags[i])
        assert_true(DateFieldFormat.from_locale(none_tags[i]) == DateFieldFormat.iso(), none_tags[i])


def test_builders_bidi_stripping_and_bounds() raises:
    var custom = DateFieldFormat.custom(DateOrder.Ymd, "年", "月", "日", False, False)
    assert_equal(custom.format_ymd(2026, 3, 9), "2026年3月9日")
    parse_is(custom, "2026年3月9日", 2026, 3, 9)

    var sep_fmt = DateFieldFormat.from_locale("hu-HU").with_separator("-")
    assert_equal(sep_fmt.format_ymd(2026, 3, 9), "2026-03-09")
    assert_equal(sep_fmt.trailing(), "")

    var custom_seps = DateFieldFormat.from_order(DateOrder.Dmy).with_separators(". ", " / ", "!").with_padding(False, False)
    assert_equal(custom_seps.format_ymd(2026, 3, 9), "9. 3 / 2026!")
    parse_is(custom_seps, "9. 3 / 2026!", 2026, 3, 9)

    var de = DateFieldFormat.from_locale("de-DE")
    parse_is(de, "\u200E09.\u200F03.2026\u202C", 2026, 3, 9)
    parse_none(de, "29.02.2026")
    parse_is(de, "29.02.2024", 2024, 2, 29)
    parse_none(de, String(" ") * 60 + "09.03.2026")


def test_parse_ymd_trims_spaces_and_accepts_unpadded_iso() raises:
    var de = DateFieldFormat.from_locale("de-DE")
    parse_is(de, "9. 3. 2026", 2026, 3, 9)
    parse_is(de, "09 . 03 . 2026", 2026, 3, 9)
    parse_is(de, "2026-3-9", 2026, 3, 9)
    parse_is(de, "2026 - 3 - 9", 2026, 3, 9)
    var cs = DateFieldFormat.from_locale("cs-CZ")
    parse_is(cs, "9.3.2026", 2026, 3, 9)
    parse_is(cs, "9.  3.  2026", 2026, 3, 9)
    var us = DateFieldFormat.from_locale("en-US")
    parse_is(us, "3 / 9 / 2026", 2026, 3, 9)
    parse_is(us, "2026-3-9", 2026, 3, 9)
    var ws = DateFieldFormat.custom(DateOrder.Ymd, " ", " ", "", False, False)
    parse_is(ws, "2026 3 9", 2026, 3, 9)
    parse_is(ws, "2026   3  9", 2026, 3, 9)
    parse_none(ws, "20260309")
    parse_none(de, "26-3-9")
    parse_none(de, "2026-003-9")
    parse_none(de, "2026-2-29")
    parse_none(de, "2026-3-9-1")


def test_decimal_symbols() raises:
    assert_true(DecimalSymbols.default() == DecimalSymbols.new(46, 44))
    assert_true(DecimalSymbols.from_locale("en-US") == DecimalSymbols.new(46, 44))
    assert_true(DecimalSymbols.from_locale("de-DE") == DecimalSymbols.new(44, 46))
    assert_true(DecimalSymbols.from_locale("fr-FR") == DecimalSymbols.new(44, 0x202F))
    assert_true(DecimalSymbols.from_locale("sv-SE") == DecimalSymbols.new(44, 0xA0))
    assert_true(DecimalSymbols.from_locale("de-CH") == DecimalSymbols.new(46, 39))
    assert_true(DecimalSymbols.from_locale("es-MX") == DecimalSymbols.new(46, 44))
    assert_true(DecimalSymbols.from_locale("es-ES") == DecimalSymbols.new(44, 46))
    assert_true(DecimalSymbols.from_locale("") == DecimalSymbols.default())
    assert_true(DecimalSymbols.from_locale("POSIX") == DecimalSymbols.default())


def test_date_locale_data_default() raises:
    var d = DateLocaleData.default()
    assert_equal(len(d.months), 12)
    assert_equal(d.months[3], "April")
    assert_equal(d.weekdays_full[6], "Saturday")
    assert_equal(d.pm, "PM")
    assert_true(not d.months_format)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
