# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CLDR plural categories (the `PluralCategory` enum of upstream `format.rs`).

Port notes: the Rust enum becomes integer constants, in upstream's `ALL` order. The per-locale
plural rules (`plural`, `plural_i64`) and the rest of `format.rs` are not ported yet; only the
category vocabulary is here, for the ICU selector code and its smoke driver.
"""

comptime PLURAL_ZERO = 0
comptime PLURAL_ONE = 1
comptime PLURAL_TWO = 2
comptime PLURAL_FEW = 3
comptime PLURAL_MANY = 4
comptime PLURAL_OTHER = 5


def plural_all() -> List[Int]:
    """Every category, in upstream `PluralCategory::ALL` order."""
    var out = List[Int]()
    out.append(PLURAL_ZERO)
    out.append(PLURAL_ONE)
    out.append(PLURAL_TWO)
    out.append(PLURAL_FEW)
    out.append(PLURAL_MANY)
    out.append(PLURAL_OTHER)
    return out^


def plural_name(category: Int) -> String:
    """The CLDR keyword for `category` (`zero`, `one`, ... `other`)."""
    if category == PLURAL_ZERO:
        return "zero"
    if category == PLURAL_ONE:
        return "one"
    if category == PLURAL_TWO:
        return "two"
    if category == PLURAL_FEW:
        return "few"
    if category == PLURAL_MANY:
        return "many"
    return "other"
