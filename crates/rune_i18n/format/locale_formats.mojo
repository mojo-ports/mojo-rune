# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LocaleFormats`: CLDR plural selection, number formatting and list formatting for one BCP 47 tag.

Port notes: upstream wraps a crate-private `Formats` struct; it is folded into `LocaleFormats` here
(the `wasm32` `Formats` is not ported). It lives in its own file because `cldr/plurals.mojo` imports the
`PLURAL_*` constants from `format/mod.mojo`, and `format/mod.mojo` cannot import `cldr` back. Plural
categories are the integer constants of `format/mod.mojo`. The date, time, relative, month / weekday
name, day-period and ICU entry points (`date_time`, `relative`, `month_names`, `weekday_names`,
`day_periods`, `date_locale_data`, `format_icu`, `date_field_format`, `hour_cycle`, `first_day_of_week`)
need `format/datetime` and `icu` (part 82.8) and are not ported yet. Items are `List[String]`.
"""

from rune_core.locale import DecimalSymbols
from rune_i18n.cldr.mod import Resolved
from rune_i18n.cldr.types import LocaleId, locale_parse_or_und
from rune_i18n.decimal import Decimal, FloatPrecision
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
