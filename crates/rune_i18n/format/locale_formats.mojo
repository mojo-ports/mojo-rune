# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LocaleFormats`: CLDR plural selection, number formatting and list formatting for one BCP 47 tag.

Port notes: upstream wraps a crate-private `Formats` struct; it is folded into `LocaleFormats` here
(the `wasm32` `Formats` is not ported). It lives in its own file because `cldr/plurals.mojo` imports the
`PLURAL_*` constants from `format/mod.mojo`, and `format/mod.mojo` cannot import `cldr` back. Plural
categories are the integer constants of `format/mod.mojo`. The date, time, relative, month / weekday
name, day-period and ICU entry points (`date_time`, `relative`, `month_names`, `weekday_names`,
`day_periods`, `date_locale_data`, `format_icu`, `date_field_format`, `hour_cycle`, `first_day_of_week`)
are added here over `format/datetime`; `format_icu` lives in `icu/mod.mojo` as a free function
(`format_icu(formats, template, args)`) because `icu` imports this module. `relative` re-runs the
body of `datetime.format_relative` here, because that function takes non-capturing function pointers
and the plural and number formatters need `self`. Items are `List[String]`.
"""

from rune_core.hour_cycle import HourCycle, from_locale_tag
from rune_core.locale import DateFieldFormat, DateLocaleData, DecimalSymbols, NameWidth, Weekday
from rune_i18n.cldr.mod import Resolved
from rune_i18n.cldr.types import LocaleId, locale_parse_or_und
from rune_i18n.decimal import Decimal, FloatPrecision
from rune_i18n.format.datetime import (
    DateSkeleton,
    RelativeNumeric,
    TimeZone,
    date_locale_data as _date_locale_data,
    day_periods as _day_periods,
    format_date_time,
    month_names as _month_names,
    weekday_names as _weekday_names,
)
from rune_i18n.format.relative_data import (
    auto_term,
    future,
    lookup as relative_lookup,
    past,
    relative_locales,
    unit_noun,
)
from rune_i18n.locale import normalize_tag_sep


struct LocaleFormats(Copyable):
    """One locale's formatters resolved eagerly into compact static CLDR table indices (falling back
    along CLDR `parentLocales` to the root locale `und`)."""

    var tag: String
    var locale: LocaleId
    var resolved: Resolved

    def __init__(out self, tag: String):
        """Formatters for `tag`, falling back to the root locale (`und`) if `tag` is empty or invalid."""
        var normalized = normalize_tag_sep(String(tag.strip()))
        self.locale = locale_parse_or_und(normalized)
        self.resolved = Resolved.for_locale(self.locale)
        self.tag = normalized

    def plural(self, count: UInt64) -> Int:
        """The CLDR cardinal plural category for `count` in this locale."""
        return self.resolved.plural(count)

    def plural_i64(self, count: Int) -> Int:
        """Like `plural` for a signed count (uses its absolute value)."""
        return self.resolved.plural(UInt64(count) if count >= 0 else UInt64(-(count + 1)) + 1)

    def plural_decimal(self, count: Decimal) -> Int:
        """The cardinal plural category for `count`, preserving visible fractional digits and zeros."""
        return self.resolved.plural_decimal(count)

    def integer(self, n: Int) -> String:
        """`n` with this locale's digits and grouping."""
        return self.resolved.format_decimal(Decimal.from_int(n))

    def decimal(self, n: Float64, max_fraction: Int) raises -> String:
        """`n` rounded half away from zero to `max_fraction` digits, with trailing zeros
        dropped. Upstream falls back to `format!("{n}")` for NaN and infinity; here that raises."""
        var value = Decimal.try_from_f64_round_trip(n)
        value.round_half_expand(-max_fraction)
        value.trim_end()
        return self.resolved.format_decimal(value)

    def format_decimal(self, value: Decimal) -> String:
        """`value` with this locale's digits, grouping and decimal separator, keeping its exact scale."""
        return self.resolved.format_decimal(value)

    def list(self, items: List[String]) -> String:
        """`items` joined as this locale's long conjunction list."""
        return self.resolved.list_and(items)

    def list_or(self, items: List[String]) -> String:
        """`items` joined as this locale's long disjunction list."""
        return self.resolved.list_or(items)

    def decimal_symbols(self) -> DecimalSymbols:
        return self.resolved.decimal_symbols()

    def ordinal(self, count: UInt64) -> Int:
        """The CLDR ordinal plural category for `count` in this locale."""
        return self.resolved.ordinal(count)

    def ordinal_i64(self, count: Int) -> Int:
        return self.resolved.ordinal(UInt64(count) if count >= 0 else UInt64(-(count + 1)) + 1)

    def date_field_format(self) -> DateFieldFormat:
        """Short numeric date segment order, separators and padding for this locale."""
        return DateFieldFormat.from_locale(self.tag)

    def hour_cycle(self) -> HourCycle:
        """Default 12-hour vs 24-hour clock cycle (honoring `-u-hc-*`); `H24` if unknown."""
        var h = from_locale_tag(self.tag)
        if h:
            return h.value()
        return HourCycle.H24

    def first_day_of_week(self) -> Weekday:
        """First day of the week (honoring `-u-fw-*` and CLDR `weekData`)."""
        return Weekday.first_day_from_locale(self.tag)

    def date_time(self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone) -> String:
        """`epoch_ms` as a localized date and/or time per `skeleton` in `tz`."""
        return format_date_time(self.tag, self.hour_cycle(), epoch_ms, skeleton, tz)

    def date(self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone) -> String:
        return self.date_time(epoch_ms, skeleton, tz)

    def time(self, epoch_ms: Int, skeleton: DateSkeleton, tz: TimeZone) -> String:
        return self.date_time(epoch_ms, skeleton, tz)

    def relative(self, value: Int, unit: Int, numeric: RelativeNumeric) -> String:
        """Relative offset (negative = past) in `unit` (`UNIT_*`); `Auto` prefers words like "yesterday"."""
        var id = relative_lookup(self.tag)
        var table = relative_locales()
        ref data = table[id]
        if numeric == RelativeNumeric.Auto:
            var term = auto_term(data, value, unit)
            if term:
                return term.value()
        var abs_v = value if value >= 0 else -value
        var cat = self.plural(UInt64(abs_v))
        var num = self.resolved.format_decimal(Decimal.from_int(abs_v))
        var noun = unit_noun(data, unit, cat)
        var rest = past(data) if value < 0 else future(data)
        var out = String("")
        while True:
            var found = rest.find("{")
            if not found:
                break
            var brace = found.value()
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

    def month_names(self, width: NameWidth) -> List[String]:
        """Standalone month names (January..December) at `width`."""
        return _month_names(self.tag, width)

    def weekday_names(self, width: NameWidth) -> List[String]:
        """Standalone weekday names (Sunday..Saturday) at `width`."""
        return _weekday_names(self.tag, width)

    def day_periods(self) -> Tuple[String, String]:
        """Localized 12-hour day-period markers `(AM, PM)`."""
        return _day_periods(self.tag)

    def date_locale_data(self) -> DateLocaleData:
        return _date_locale_data(self.tag)
