# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format_datetime_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream tests of the date, time and relative-time formatters (all 5), ported as-is.

Port notes: `TimeZone::Utc` is `TimeZone.utc()` and `FixedOffset(n)` is `TimeZone.fixed_offset(n)`;
`RelativeUnit` is the `UNIT_*` integers. `tracked_reads(closure)` is `st.begin()` and
`st.end_frame_into(reads)`, and the `I18n` reads take the explicit `TrackedState`. The `static`
catalog is a local `I18n`. `DateLocaleData.months_format` is an `Optional[List[String]]`.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.locale import NameWidth
from rune_core.tracked.mod import Reads, TrackedState
from rune_i18n.catalog.mod import Catalog, LocaleInfo
from rune_i18n.catalog.spans import Messages
from rune_i18n.format.datetime import DateSkeleton, RelativeNumeric, TimeZone
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.format.relative_data import UNIT_DAY, UNIT_MINUTE, UNIT_SECOND, UNIT_WEEK
from rune_i18n.i18n import I18n

comptime I64_MIN = -9223372036854775807 - 1
# 2026-03-03T14:05:09Z (Tuesday)
comptime MAR_3_2026_1405_UTC = 1772546709000
# 2026-03-03T23:30:00Z (rolls over to 2026-03-04 at UTC+02:00)
comptime MAR_3_2026_2330_UTC = 1772580600000
# 2026-03-09T14:05:09Z (Monday)
comptime MAR_9_2026_1405_UTC = 1773065109000
# 2026-12-19T14:05:09Z (Saturday)
comptime DEC_19_2026_1405_UTC = 1797689109000


def test_date_time_skeletons_across_locales_and_timezones() raises:
    var utc = TimeZone.utc()
    var de = LocaleFormats("de")
    assert_equal(de.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "3. M\u00e4rz 2026")
    assert_equal(de.date(MAR_3_2026_1405_UTC, DateSkeleton.EEEE, utc), "Dienstag")
    assert_equal(de.time(MAR_3_2026_1405_UTC, DateSkeleton.Jm, utc), "14:05")

    var en = LocaleFormats("en-US")
    assert_equal(en.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "March 3, 2026")
    assert_equal(en.date(MAR_3_2026_1405_UTC, DateSkeleton.MMMEd, utc), "Tue, Mar 3")
    assert_equal(en.time(MAR_3_2026_1405_UTC, DateSkeleton.Jm, utc), "2:05 PM")
    assert_equal(en.time(MAR_3_2026_1405_UTC, DateSkeleton.Hm, utc), "14:05")

    var ja = LocaleFormats("ja")
    assert_equal(ja.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "2026\u5e743\u67083\u65e5")
    assert_equal(ja.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMM, utc), "2026\u5e743\u6708")

    # FixedOffset shifts wall-clock time and date rollover deterministically.
    assert_equal(
        de.date_time(MAR_3_2026_2330_UTC, DateSkeleton.YMMMdJm, TimeZone.fixed_offset(2 * 3600)),
        "4. M\u00e4rz 2026, 01:30",
    )
    assert_equal(en.time(MAR_3_2026_1405_UTC, DateSkeleton.Hm, TimeZone.fixed_offset(-5 * 3600)), "09:05")


def test_polish_french_and_japanese_standalone_vs_genitive_months_and_date_locale_data() raises:
    var utc = TimeZone.utc()
    var pl = LocaleFormats("pl")
    var pl_wide = pl.month_names(NameWidth.Wide)
    assert_equal(pl_wide[0], "stycze\u0144")
    assert_equal(pl_wide[2], "marzec")
    assert_equal(pl_wide[3], "kwiecie\u0144")
    # Standalone heading uses nominative; full date uses genitive.
    assert_equal(pl.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMM, utc), "marzec 2026")
    assert_equal(pl.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "3 marca 2026")

    var pl_data = pl.date_locale_data()
    assert_equal(pl_data.months[0], "stycze\u0144")
    assert_equal(pl_data.months_format.value()[2], "marca")

    var fr = LocaleFormats("fr")
    assert_equal(fr.month_names(NameWidth.Wide)[0], "janvier")
    assert_equal(fr.date_locale_data().months[0], "janvier")

    var ja = LocaleFormats("ja")
    var periods = ja.day_periods()
    assert_equal(periods[0], "\u5348\u524d")
    assert_equal(periods[1], "\u5348\u5f8c")
    assert_equal(ja.weekday_names(NameWidth.Wide)[0], "\u65e5\u66dc\u65e5")
    assert_equal(ja.weekday_names(NameWidth.Short)[2], "\u706b")


def test_relative_time_auto_always_plurals_and_i64_min_safety() raises:
    var auto = RelativeNumeric.Auto
    var always = RelativeNumeric.Always
    var ja = LocaleFormats("ja")
    assert_equal(ja.relative(-1, UNIT_DAY, auto), "\u6628\u65e5")
    assert_equal(ja.relative(-1, UNIT_DAY, always), "1 \u65e5\u524d")
    assert_equal(ja.relative(3, UNIT_DAY, auto), "3 \u65e5\u5f8c")

    var en = LocaleFormats("en")
    assert_equal(en.relative(-1, UNIT_DAY, auto), "yesterday")
    assert_equal(en.relative(-1, UNIT_DAY, always), "1 day ago")
    assert_equal(en.relative(3, UNIT_DAY, auto), "in 3 days")
    assert_equal(en.relative(-5, UNIT_MINUTE, auto), "5 minutes ago")
    assert_equal(en.relative(-1, UNIT_WEEK, auto), "last week")
    assert_equal(en.relative(0, UNIT_SECOND, auto), "now")

    var de = LocaleFormats("de")
    assert_equal(de.relative(-1, UNIT_DAY, auto), "gestern")
    assert_equal(de.relative(-1, UNIT_DAY, always), "vor 1 Tag")
    assert_equal(de.relative(-3, UNIT_DAY, always), "vor 3 Tagen")

    var pl = LocaleFormats("pl")
    assert_equal(pl.relative(-1, UNIT_DAY, auto), "wczoraj")
    assert_equal(pl.relative(1, UNIT_DAY, always), "za 1 dzie\u0144")
    assert_equal(pl.relative(3, UNIT_DAY, always), "za 3 dni")

    # `i64::MIN` must never overflow when computing `abs` or formatting digits.
    var extreme = en.relative(I64_MIN, UNIT_DAY, always)
    assert_true("days ago" in extreme)
    assert_true("9,223,372,036,854,775,808" in extreme)


def test_i18n_date_and_relative_methods_reactively_track_locale_switches() raises:
    var st = TrackedState()
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en-US", "English", False))
    locales.append(LocaleInfo.new("de", "de-DE", "Deutsch", False))
    locales.append(LocaleInfo.new("ja", "ja-JP", "\u65e5\u672c\u8a9e", False))
    var messages = List[Messages]()
    for _ in range(3):
        messages.append(Messages.new("", List[UInt8]()))
    var i18n = I18n(Catalog.new(List[String](), List[String](), List[List[Int]](), locales^, messages^))
    var utc = TimeZone.utc()

    st.begin()
    var en_date = i18n.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc, st)
    var reads1 = Reads()
    st.end_frame_into(reads1)
    assert_equal(en_date, "March 3, 2026")
    assert_false(reads1.changed(st))

    assert_true(i18n.set_locale(1, st))
    assert_true(reads1.changed(st))
    st.begin()
    var de_date = i18n.date(MAR_3_2026_1405_UTC, DateSkeleton.YMMMMd, utc, st)
    var reads2 = Reads()
    st.end_frame_into(reads2)
    assert_equal(de_date, "3. M\u00e4rz 2026")
    assert_false(reads2.changed(st))

    assert_true(i18n.set_locale(2, st))
    assert_true(reads2.changed(st))
    st.begin()
    var ja_rel = i18n.relative(-1, UNIT_DAY, RelativeNumeric.Auto, st)
    var reads3 = Reads()
    st.end_frame_into(reads3)
    assert_equal(ja_rel, "\u6628\u65e5")
    assert_false(reads3.changed(st))

    st.begin()
    var ja_data = i18n.date_locale_data(st)
    var reads4 = Reads()
    st.end_frame_into(reads4)
    assert_equal(ja_data.am, "\u5348\u524d")
    assert_true(i18n.set_locale(0, st))
    assert_true(reads3.changed(st))
    assert_true(reads4.changed(st))


def test_un_m49_numeric_region_dates_match_cldr_parents() raises:
    var utc = TimeZone.utc()
    var tags_a = List[String]()
    for t in ["es-419", "es_419", "ES-419", "es-Latn-419", "es-419-u-ca-gregory"]:
        tags_a.append(t)
    for tag in tags_a:
        var fmt = LocaleFormats(tag)
        assert_equal(fmt.date(DEC_19_2026_1405_UTC, DateSkeleton.YMd, utc), "19/12/2026")
        assert_equal(fmt.date(MAR_9_2026_1405_UTC, DateSkeleton.YMd, utc), "9/3/2026")

    var es_419 = LocaleFormats("es-419")
    assert_equal(es_419.date_time(DEC_19_2026_1405_UTC, DateSkeleton.YMdJm, utc), "19/12/2026, 14:05")
    assert_equal(es_419.date(DEC_19_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "19 de diciembre de 2026")
    assert_equal(es_419.decimal(1234567.89, 2), "1,234,567.89")
    assert_equal(
        LocaleFormats("es-419-u-hc-h12").date_time(DEC_19_2026_1405_UTC, DateSkeleton.YMdJm, utc),
        "19/12/2026, 2:05 p. m.",
    )

    var tags_b = List[String]()
    for t in ["en-001", "en-150", "en_001"]:
        tags_b.append(t)
    for tag in tags_b:
        var fmt = LocaleFormats(tag)
        assert_equal(fmt.date(DEC_19_2026_1405_UTC, DateSkeleton.YMd, utc), "19/12/2026")
        assert_equal(fmt.date(MAR_9_2026_1405_UTC, DateSkeleton.YMd, utc), "09/03/2026")
        assert_equal(fmt.date(DEC_19_2026_1405_UTC, DateSkeleton.YMMMMd, utc), "19 December 2026")

    # `ar-001` inherits `ar-EG` (`dd/MM/y`) via `likely_region`, not full CLDR `ar-001`.
    var ar_001 = LocaleFormats("ar-001")
    assert_equal(ar_001.date(DEC_19_2026_1405_UTC, DateSkeleton.YMd, utc), "19/12/2026")
    assert_equal(ar_001.date(MAR_9_2026_1405_UTC, DateSkeleton.YMd, utc), "09/03/2026")

    var cases = List[Tuple[String, String, String]]()
    cases.append(("es-ES", "19/12/2026", "9/3/2026"))
    cases.append(("es-CO", "19/12/2026", "09/03/2026"))
    cases.append(("es-MX", "19/12/2026", "09/03/2026"))
    cases.append(("pt-PT", "19/12/2026", "09/03/2026"))
    cases.append(("es-US", "12/19/2026", "3/9/2026"))
    cases.append(("en-US", "12/19/2026", "3/9/2026"))
    cases.append(("en-GB", "19/12/2026", "09/03/2026"))
    cases.append(("und", "2026-12-19", "2026-03-09"))
    cases.append(("und-419", "2026-12-19", "2026-03-09"))
    for c in cases:
        var fmt = LocaleFormats(c[0])
        assert_equal(fmt.date(DEC_19_2026_1405_UTC, DateSkeleton.YMd, utc), c[1])
        assert_equal(fmt.date(MAR_9_2026_1405_UTC, DateSkeleton.YMd, utc), c[2])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
