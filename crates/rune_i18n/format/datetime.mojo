# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format/datetime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Locale-aware date, time, relative time, and calendar-name formatting (native backend).

Port notes: only the native (non `wasm32`) path is ported. Rust enums become Mojo enums, except
`TimeZone` (its `FixedOffset(i32)` payload) which is a struct with constructors, and `RelativeUnit`
(integer `UNIT_*` constants, defined in `format/relative_data.mojo` to avoid an import cycle, and
re-exported here). `PluralCategory` is the integer constants of `format/mod.mojo`. The closures
`plural_fn` and `num_fn` of `format_relative` are plain function pointers. Rust `write!` becomes string
concatenation. `DateLocaleData` carries no closure formatters in rune_core.
"""

from rune_core.hour_cycle import HourCycle
from rune_core.locale import DateFieldFormat, DateLocaleData, NameWidth
from rune_core.time.local import LocalTime
from rune_i18n.format.names_data import (
    DateLayout,
    am,
    locales,
    lookup as names_lookup,
    month_slice,
    months_abbr,
    months_format,
    months_wide,
    pipe_nth,
    pm,
    split_12,
    split_7,
    weekday_slice,
    weekdays_abbr,
    weekdays_short,
    weekdays_wide,
)
from rune_i18n.format.relative_data import (
    UNIT_DAY,
    UNIT_HOUR,
    UNIT_MINUTE,
    UNIT_MONTH,
    UNIT_QUARTER,
    UNIT_SECOND,
    UNIT_WEEK,
    UNIT_YEAR,
    auto_term,
    future,
    past,
    relative_locales,
    unit_noun,
    lookup as relative_lookup,
)


enum DateSkeleton(Copyable, ImplicitlyCopyable, Equatable):
    """CLDR date and time formatting skeleton."""

    case YMd
    case YMMMd
    case YMMMMd
    case MMMEd
    case YMMMMEEEEd
    case YMMMM
    case MMMd
    case EEEE
    case Jm
    case Jms
    case Hm
    case Hms
    case MMMEdJm
    case YMMMdJm
    case YMdJm


struct TimeZone(Copyable, ImplicitlyCopyable, Equatable):
    """Time zone used when formatting an epoch-millisecond timestamp."""

    comptime LOCAL = 0
    comptime UTC = 1
    comptime FIXED = 2

    var kind: Int
    var offset: Int

    def __init__(out self, kind: Int, offset: Int):
        self.kind = kind
        self.offset = offset

    @staticmethod
    def local() -> TimeZone:
        return TimeZone(TimeZone.LOCAL, 0)

    @staticmethod
    def utc() -> TimeZone:
        return TimeZone(TimeZone.UTC, 0)

    @staticmethod
    def fixed_offset(secs: Int) -> TimeZone:
        return TimeZone(TimeZone.FIXED, secs)


enum RelativeNumeric(Copyable, ImplicitlyCopyable, Equatable):
    """`Auto` uses named words ("yesterday"); `Always` always uses numeric wording."""

    case Auto
    case Always


def _pad2(v: Int) -> String:
    var s = String(v)
    if v >= 0 and v < 10:
        return "0" + s
    return s


def _write_time(
    lt: LocalTime, names_am: String, names_pm: String, period_before_time: Bool, hour_cycle: HourCycle,
    with_seconds: Bool, force_24: Bool,
) -> String:
    var out = String("")
    if force_24 or hour_cycle.is_24_hour():
        out += _pad2(lt.hour) + ":" + _pad2(lt.minute)
        if with_seconds:
            out += ":" + _pad2(lt.second)
    else:
        var h12 = lt.hour % 12
        if h12 == 0:
            h12 = 12
        var period = names_am if lt.hour < 12 else names_pm
        if period_before_time:
            out += period + " "
        out += String(h12) + ":" + _pad2(lt.minute)
        if with_seconds:
            out += ":" + _pad2(lt.second)
        if not period_before_time:
            out += " " + period
    return out^


def _is_cjk_md(layout: DateLayout) -> Bool:
    return layout == DateLayout.JaCjk or layout == DateLayout.ZhCjk


def _is_dmy(layout: DateLayout) -> Bool:
    return layout == DateLayout.EnGb or layout == DateLayout.DayMonthYear or layout == DateLayout.CommaWeekdayDmy


def _write_date_part(
    sk: DateSkeleton, lt: LocalTime, month_idx: Int, dow: Int, layout: DateLayout, names_id: Int
) -> String:
    var names = locales()[names_id]
    var y = String(lt.year)
    var d = String(lt.day)
    var mo = String(lt.month)
    var m_format_opt = months_format(names)
    var m_format = pipe_nth(m_format_opt.value() if m_format_opt else months_wide(names), month_idx)
    if sk == DateSkeleton.YMMMM:
        var m = pipe_nth(months_wide(names), month_idx)
        if _is_cjk_md(layout):
            return y + "年" + m
        if layout == DateLayout.KoCjk:
            return y + "년 " + m
        if layout == DateLayout.HuDot:
            return y + ". " + m
        if layout == DateLayout.LtYear:
            return y + " m. " + m
        if layout == DateLayout.DeConnector:
            return m + " de " + y
        return m + " " + y
    if sk == DateSkeleton.YMMMMd:
        if layout == DateLayout.EnUs:
            return m_format + " " + d + ", " + y
        if _is_dmy(layout):
            return d + " " + m_format + " " + y
        if layout == DateLayout.DotDay:
            return d + ". " + m_format + " " + y
        if layout == DateLayout.DeConnector:
            return d + " de " + m_format + " de " + y
        if _is_cjk_md(layout):
            return y + "年" + mo + "月" + d + "日"
        if layout == DateLayout.KoCjk:
            return y + "년 " + mo + "월 " + d + "일"
        if layout == DateLayout.HuDot:
            return y + ". " + m_format + " " + d + "."
        return y + " m. " + m_format + " " + d + " d."
    if sk == DateSkeleton.YMMMd:
        var m_abbr = pipe_nth(months_abbr(names), month_idx)
        if layout == DateLayout.EnUs:
            return m_abbr + " " + d + ", " + y
        if _is_dmy(layout):
            return d + " " + m_abbr + " " + y
        if layout == DateLayout.DotDay:
            return d + ". " + m_abbr + " " + y
        if layout == DateLayout.DeConnector:
            return d + " " + m_abbr + " " + y
        if _is_cjk_md(layout):
            return y + "年" + mo + "月" + d + "日"
        if layout == DateLayout.KoCjk:
            return y + "년 " + mo + "월 " + d + "일"
        if layout == DateLayout.HuDot:
            return y + ". " + m_abbr + " " + d + "."
        return y + "-" + _pad2(lt.month) + "-" + _pad2(lt.day)
    if sk == DateSkeleton.MMMd:
        var m_abbr = pipe_nth(months_abbr(names), month_idx)
        if layout == DateLayout.EnUs:
            return m_abbr + " " + d
        if layout == DateLayout.DotDay:
            return d + ". " + m_abbr
        if _is_cjk_md(layout):
            return mo + "月" + d + "日"
        if layout == DateLayout.KoCjk:
            return mo + "월 " + d + "일"
        if layout == DateLayout.HuDot:
            return m_abbr + " " + d + "."
        return d + " " + m_abbr
    if sk == DateSkeleton.MMMEd:
        var m_abbr = pipe_nth(months_abbr(names), month_idx)
        var wd = pipe_nth(weekdays_abbr(names), dow)
        if layout == DateLayout.EnUs:
            return wd + ", " + m_abbr + " " + d
        if layout == DateLayout.DotDay:
            return wd + ", " + d + ". " + m_abbr
        if layout == DateLayout.JaCjk:
            return mo + "月" + d + "日(" + wd + ")"
        if layout == DateLayout.ZhCjk:
            return mo + "月" + d + "日" + wd
        if layout == DateLayout.KoCjk:
            return mo + "월 " + d + "일 (" + wd + ")"
        if layout == DateLayout.HuDot:
            return m_abbr + " " + d + "., " + wd
        if layout == DateLayout.DayMonthYear:
            return wd + " " + d + " " + m_abbr
        return wd + ", " + d + " " + m_abbr
    if sk == DateSkeleton.YMMMMEEEEd:
        var wd = pipe_nth(weekdays_wide(names), dow)
        if layout == DateLayout.EnUs:
            return wd + ", " + m_format + " " + d + ", " + y
        if layout == DateLayout.DotDay:
            return wd + ", " + d + ". " + m_format + " " + y
        if layout == DateLayout.DayMonthYear:
            return wd + " " + d + " " + m_format + " " + y
        if layout == DateLayout.DeConnector:
            return wd + ", " + d + " de " + m_format + " de " + y
        if _is_cjk_md(layout):
            return y + "年" + mo + "月" + d + "日" + wd
        if layout == DateLayout.KoCjk:
            return y + "년 " + mo + "월 " + d + "일 " + wd
        if layout == DateLayout.HuDot:
            return y + ". " + m_format + " " + d + "., " + wd
        if layout == DateLayout.LtYear:
            return y + " m. " + m_format + " " + d + " d., " + wd
        return wd + ", " + d + " " + m_format + " " + y
    return String("")


def format_date_time(
    tag: String, hour_cycle: HourCycle, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone
) -> String:
    var lt: LocalTime
    if tz.kind == TimeZone.LOCAL:
        lt = LocalTime.at(epoch_ms)
    elif tz.kind == TimeZone.UTC:
        lt = LocalTime.at_offset(epoch_ms, 0)
    else:
        lt = LocalTime.at_offset(epoch_ms, tz.offset)
    var secs = epoch_ms // 1000 + lt.offset
    var days = secs // 86400
    # 1970-01-01 was a Thursday (4 where Sunday = 0).
    var dow = (days % 7 + 4) % 7
    var month_idx = min(max(lt.month - 1, 0), 11)

    var found = names_lookup(tag)
    var layout = found.layout
    var names = locales()[found.id]
    var a = am(names)
    var p = pm(names)
    var before = names.period_before_time

    if skeleton == DateSkeleton.YMd:
        return DateFieldFormat.from_locale(tag).format_ymd(Int32(lt.year), UInt8(lt.month), UInt8(lt.day))
    if skeleton == DateSkeleton.EEEE:
        return pipe_nth(weekdays_wide(names), dow)
    if skeleton == DateSkeleton.YMdJm:
        var out = DateFieldFormat.from_locale(tag).format_ymd(Int32(lt.year), UInt8(lt.month), UInt8(lt.day))
        return out + ", " + _write_time(lt, a, p, before, hour_cycle, False, False)
    if skeleton == DateSkeleton.Jm:
        return _write_time(lt, a, p, before, hour_cycle, False, False)
    if skeleton == DateSkeleton.Jms:
        return _write_time(lt, a, p, before, hour_cycle, True, False)
    if skeleton == DateSkeleton.Hm:
        return _write_time(lt, a, p, before, hour_cycle, False, True)
    if skeleton == DateSkeleton.Hms:
        return _write_time(lt, a, p, before, hour_cycle, True, True)
    if skeleton == DateSkeleton.MMMEdJm:
        return (
            _write_date_part(DateSkeleton.MMMEd, lt, month_idx, dow, layout, found.id)
            + ", "
            + _write_time(lt, a, p, before, hour_cycle, False, False)
        )
    if skeleton == DateSkeleton.YMMMdJm:
        return (
            _write_date_part(DateSkeleton.YMMMd, lt, month_idx, dow, layout, found.id)
            + ", "
            + _write_time(lt, a, p, before, hour_cycle, False, False)
        )
    return _write_date_part(skeleton, lt, month_idx, dow, layout, found.id)


def format_relative(
    tag: String,
    value: Int,
    unit: Int,
    numeric: RelativeNumeric,
    plural_fn: def(Int) thin -> Int,
    num_fn: def(Int) thin -> String,
) -> String:
    var id = relative_lookup(tag)
    var table = relative_locales()
    ref data = table[id]
    if numeric == RelativeNumeric.Auto:
        var term = auto_term(data, value, unit)
        if term:
            return term.value()
    var abs_v = value if value >= 0 else -value
    var cat = plural_fn(abs_v)
    var num = num_fn(abs_v)
    var noun = unit_noun(data, unit, cat)
    var pattern = past(data) if value < 0 else future(data)
    var out = String("")
    var rest = pattern
    while True:
        var found_brace = rest.find("{")
        if not found_brace:
            break
        var brace = found_brace.value()
        out += String(rest[byte=0:brace])
        var tail = String(rest[byte=brace:])
        if tail.startswith("{0}"):
            out += num
            rest = String(tail[byte=3:])
        elif tail.startswith("{u}"):
            out += noun
            rest = String(tail[byte=3:])
        else:
            out += "{"
            rest = String(tail[byte=1:])
    out += rest
    return out^


def month_names(tag: String, width: NameWidth) -> List[String]:
    var found = names_lookup(tag)
    return split_12(month_slice(locales()[found.id], width))


def weekday_names(tag: String, width: NameWidth) -> List[String]:
    var found = names_lookup(tag)
    return split_7(weekday_slice(locales()[found.id], width))


def day_periods(tag: String) -> Tuple[String, String]:
    var found = names_lookup(tag)
    var names = locales()[found.id]
    return (am(names), pm(names))


def date_locale_data(tag: String) -> DateLocaleData:
    var found = names_lookup(tag)
    var layout = found.layout
    var names = locales()[found.id]
    var month_title = String("{month} {year}")
    var day_label = String("{weekday}, {month} {day}, {year}")
    if layout == DateLayout.EnGb or layout == DateLayout.CommaWeekdayDmy:
        day_label = "{weekday}, {day} {month} {year}"
    elif layout == DateLayout.DotDay:
        day_label = "{weekday}, {day}. {month} {year}"
    elif layout == DateLayout.DayMonthYear:
        day_label = "{weekday} {day} {month} {year}"
    elif layout == DateLayout.DeConnector:
        month_title = "{month} de {year}"
        day_label = "{weekday}, {day} de {month} de {year}"
    elif layout == DateLayout.JaCjk:
        month_title = "{year}年{month}"
        day_label = "{year}年{month}{day}日 ({weekday})"
    elif layout == DateLayout.ZhCjk:
        month_title = "{year}年{month}"
        day_label = "{year}年{month}{day}日 {weekday}"
    elif layout == DateLayout.KoCjk:
        month_title = "{year}년 {month}"
        day_label = "{year}년 {month} {day}일 {weekday}"
    elif layout == DateLayout.HuDot:
        month_title = "{year}. {month}"
        day_label = "{year}. {month} {day}., {weekday}"
    elif layout == DateLayout.LtYear:
        month_title = "{year} m. {month}"
        day_label = "{year} m. {month} {day} d., {weekday}"
    var fmt = months_format(names)
    var months_fmt: Optional[List[String]] = None
    if fmt:
        months_fmt = Optional[List[String]](split_12(fmt.value()))
    return DateLocaleData(
        split_12(months_wide(names)),
        split_12(months_abbr(names)),
        months_fmt^,
        split_7(weekdays_short(names)),
        split_7(weekdays_wide(names)),
        am(names),
        pm(names),
        month_title,
        day_label,
    )
