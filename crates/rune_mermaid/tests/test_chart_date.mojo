# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/chart/date_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The six chart/date tests. Optional and tuple results are compared through helpers."""
from std.testing import TestSuite, assert_true, assert_equal
from rune_mermaid.chart.date import (
    DAY,
    HOUR,
    MIN,
    Span,
    Step,
    civil_from_days,
    days_from_civil,
    fields,
    format,
    parse,
    span,
    at,
)


def _opt_is(v: Optional[Float64], want: Float64) -> Bool:
    if not v:
        return False
    return v.value() == want


def _span_is(v: Optional[Span], is_months: Bool, want: Float64) -> Bool:
    if not v:
        return False
    var s = v.value().copy()
    return s.is_months == is_months and s.v == want


def _step_is(v: Optional[Step], kind: Int, ms: Float64, n: Int) -> Bool:
    if not v:
        return False
    var s = v.value().copy()
    return s.kind == kind and s.ms == ms and s.n == n


def _ymd(y: Int, m: Int, d: Int) -> Int:
    return y * 10000 + m * 100 + d


def _day_key(t: Float64) -> Int:
    var c = civil_from_days(Int(t / DAY))
    return _ymd(c[0], c[1], c[2])


def test_civil_days_round_trip() raises:
    assert_equal(days_from_civil(1970, 1, 1), 0)
    assert_equal(days_from_civil(2000, 3, 1), 11017)
    var zs = List[Int]()
    zs.append(-800000)
    zs.append(-1)
    zs.append(0)
    zs.append(59)
    zs.append(11016)
    zs.append(19723)
    zs.append(2000000)
    for z in zs:
        var c = civil_from_days(z)
        assert_equal(days_from_civil(c[0], c[1], c[2]), z)
    assert_equal(fields(Float64(days_from_civil(2024, 1, 7)) * DAY).wd, 0)


def test_reads_dayjs_formats_and_iso() raises:
    var jan5 = Float64(days_from_civil(2024, 1, 5)) * DAY
    assert_true(_opt_is(parse("2024-01-05", "YYYY-MM-DD"), jan5))
    assert_true(_opt_is(parse("05/01/2024", "DD/MM/YYYY"), jan5))
    assert_true(_opt_is(parse("2024-01-05 13:30", "YYYY-MM-DD HH:mm"), jan5 + 13.5 * HOUR))
    assert_true(_opt_is(parse("Jan 5 2024 1:30 pm", "MMM D YYYY h:mm a"), jan5 + 13.5 * HOUR))
    assert_true(_opt_is(parse("2024-01-05", "DD.MM.YY"), jan5), "falls back to ISO")
    assert_true(_opt_is(parse("1704412800", "X"), jan5))
    assert_true(not parse("2024-02-30", "YYYY-MM-DD"))
    assert_true(not parse("soon", "YYYY-MM-DD"))
    assert_true(not parse("99999999999999999999", "X"))


def test_spans_and_months() raises:
    var jan31 = Float64(days_from_civil(2024, 1, 31)) * DAY
    assert_true(_span_is(span("3d"), False, 3.0 * DAY))
    assert_true(_span_is(span("1.5h"), False, 1.5 * HOUR))
    assert_true(_span_is(span("2w"), False, 14.0 * DAY))
    assert_true(not span("3x"))
    assert_equal(
        Span(True, 1.0).after(jan31),
        Float64(days_from_civil(2024, 2, 29)) * DAY,
    )


def test_prints_d3_formats() raises:
    var t = Float64(days_from_civil(2024, 3, 7)) * DAY + 15.0 * HOUR + 4.0 * MIN
    assert_equal(format(t, "%Y-%m-%d"), "2024-03-07")
    assert_equal(format(t, "%b %-d"), "Mar 7")
    assert_equal(format(t, "%a %e %I:%M %p"), "Thu  7 03:04 PM")
    assert_equal(format(t, "%B %j %%"), "March 067 %")


def test_ticks_land_on_the_calendar() raises:
    var lo = Float64(days_from_civil(2024, 1, 3)) * DAY + HOUR
    var hi = Float64(days_from_civil(2024, 4, 20)) * DAY
    var weeks = Step(2, 0.0, 1).ticks(lo, hi, 100)
    assert_equal(_day_key(weeks[0]), _ymd(2024, 1, 7))
    for t in weeks:
        assert_equal(fields(t).wd, 0)
    var months = Step(3, 0.0, 1).ticks(lo, hi, 100)
    assert_equal(len(months), 3)
    assert_equal(_day_key(months[0]), _ymd(2024, 2, 1))
    assert_equal(_day_key(months[1]), _ymd(2024, 3, 1))
    assert_equal(_day_key(months[2]), _ymd(2024, 4, 1))
    assert_equal(len(Step(1, 0.0, 1).ticks(lo, hi, 5)), 5)
    assert_true(_step_is(Step.parse("2week"), 2, 0.0, 2))
    assert_true(_step_is(Step.parse("6hour"), 0, 6.0 * HOUR, 0))


def test_ticks_advance_past_year_9999_and_fields_roll_over_sub_ms_negative() raises:
    var lo = Float64(days_from_civil(9999, 12, 1)) * DAY
    var hi = Float64(days_from_civil(10000, 3, 1)) * DAY
    var months = Step(3, 0.0, 1).ticks(lo, hi, 100)
    assert_equal(len(months), 4)
    assert_equal(_day_key(months[0]), _ymd(9999, 12, 1))
    assert_equal(_day_key(months[1]), _ymd(10000, 1, 1))
    assert_equal(_day_key(months[2]), _ymd(10000, 2, 1))
    assert_equal(_day_key(months[3]), _ymd(10000, 3, 1))
    for k in range(1, len(months)):
        assert_true(months[k] > months[k - 1])
    var mid = Float64(days_from_civil(9999, 12, 15)) * DAY
    var aligned = Step(3, 0.0, 1).ticks(mid, hi, 100)
    assert_equal(len(aligned), 3)
    assert_equal(_day_key(aligned[0]), _ymd(10000, 1, 1))
    assert_equal(_day_key(aligned[1]), _ymd(10000, 2, 1))
    assert_equal(_day_key(aligned[2]), _ymd(10000, 3, 1))
    assert_true(not at(10000, 1, 1, 0, 0, 0, 0))
    assert_true(not at(-10000, 1, 1, 0, 0, 0, 0))
    assert_equal(len(Step(0, 1.0, 0).ticks(1e20, 1e20 + 1e10, 100)), 1)
    var f = fields(-1e-9)
    assert_equal(f.y, 1970)
    assert_equal(f.mo, 1)
    assert_equal(f.d, 1)
    assert_equal(f.h, 0)
    assert_equal(f.mi, 0)
    assert_equal(f.s, 0)
    assert_equal(f.ms, 0)
    assert_equal(f.wd, 4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
