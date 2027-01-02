# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact first-party CLDR backend: parsed tags for `negotiate` and the pre-resolved `Resolved` formatter.

Port notes: the types (`Lang`, `Script`, `Region`, `NumSys`, `LocaleId`), `parse_bcp47` and `lookup_packed`
are in `cldr/types.mojo`; the fallback chains and `parent_override` are in `cldr/fallback.mojo`; the
tables are in `likely`, `plurals`, `numbers` and `lists`. This module holds what upstream keeps in
`cldr.rs` on top of them: `ParsedTag` / `parse_maximized_tag` and `Resolved`. `Resolved` keeps the six
table indices as `Int` (upstream packs them in `u8`). List items are a `List[String]`.
"""

from rune_core.locale import DecimalSymbols
from rune_i18n.cldr.likely import maximize
from rune_i18n.cldr.lists import ROOT_AND, ROOT_OR, format_list, resolve_and, resolve_or
from rune_i18n.cldr.numbers import LATN_NU, ROOT_SYM, format_decimal, resolve, symbols
from rune_i18n.cldr.plurals import (
    Operands,
    ROOT_CARD,
    ROOT_ORD,
    eval_cardinal,
    eval_ordinal,
    resolve_cardinal,
    resolve_ordinal,
)
from rune_i18n.cldr.types import Lang, LocaleId, Region, Script, parse_bcp47
from rune_i18n.decimal import Decimal


@fieldwise_init
struct ParsedTag(Copyable):
    """Raw and UTS #35 likely-subtag-maximized subtags for `negotiate`."""

    var raw_language: Lang
    var raw_region: Optional[Region]
    var variants: List[String]
    var max_language: Lang
    var max_script: Optional[Script]
    var max_region: Optional[Region]


def parse_maximized_tag(tag: String) -> Optional[ParsedTag]:
    """Parses a BCP 47 tag (with `-` separators) and applies UTS #35 Add Likely Subtags."""
    var variants = List[String]()
    var parsed = parse_bcp47(tag, variants)
    if not parsed:
        return None
    var id = parsed.value().copy()
    var m = maximize(id.language, id.script, id.region)
    return ParsedTag(
        id.language.copy(),
        id.region.copy(),
        variants^,
        m.lang.copy(),
        m.script.copy(),
        m.region.copy(),
    )


@fieldwise_init
struct Resolved(Copyable, ImplicitlyCopyable):
    """Pre-resolved CLDR formatter indices for one locale."""

    var cardinal: Int
    var ordinal_idx: Int
    var sym: Int
    var nu: Int
    var list_and_idx: Int
    var list_or_idx: Int

    @staticmethod
    def root() -> Resolved:
        return Resolved(ROOT_CARD, ROOT_ORD, ROOT_SYM, LATN_NU, ROOT_AND, ROOT_OR)

    @staticmethod
    def for_locale(locale: LocaleId) -> Resolved:
        var sn = resolve(locale)
        return Resolved(
            resolve_cardinal(locale),
            resolve_ordinal(locale),
            sn.sym,
            sn.nu,
            resolve_and(locale),
            resolve_or(locale),
        )

    def plural(self, count: UInt64) -> Int:
        return eval_cardinal(self.cardinal, Operands.from_u64(count))

    def plural_decimal(self, count: Decimal) -> Int:
        return eval_cardinal(self.cardinal, Operands.from_decimal(count))

    def ordinal(self, count: UInt64) -> Int:
        return eval_ordinal(self.ordinal_idx, Operands.from_u64(count))

    def format_decimal(self, value: Decimal) -> String:
        return format_decimal(self.sym, self.nu, value)

    def decimal_symbols(self) -> DecimalSymbols:
        return symbols(self.sym)

    def list_and(self, items: List[String]) -> String:
        return format_list(False, self.list_and_idx, items)

    def list_or(self, items: List[String]) -> String:
        return format_list(True, self.list_or_idx, items)
