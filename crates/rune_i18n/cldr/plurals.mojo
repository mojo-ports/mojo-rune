# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr/plurals.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Table data derived from Unicode CLDR, Unicode License V3.
"""Compact CLDR cardinal (114 locales, 34 rules) and ordinal (38 locales, 24 rules) plural engine.

Port notes: the Rust `static` tables become functions returning fresh `List`s (key pools are kept as hex
strings, decoded by `hex_decode`). Plural categories are the `PLURAL_*` integer constants of
`rune_i18n.format.mod`; rule numbers are `Int`. The `match rule` arms were translated mechanically.
"""

from rune_i18n.cldr.data_util import hex_decode
from rune_i18n.cldr.fallback import plural_fallback_chain
from rune_i18n.cldr.types import LocaleId, lookup_packed
from rune_i18n.decimal import Decimal
from rune_i18n.format.mod import PLURAL_ZERO, PLURAL_ONE, PLURAL_TWO, PLURAL_FEW, PLURAL_MANY, PLURAL_OTHER

comptime ROOT_CARD = 33
comptime ROOT_ORD = 23


comptime CARD_KEYS_HEX = "6166616b616d61726173617374617a6265626762686f626c6f626e62726272786273636163656263687263736373776376637964616465646f696473626565656c656e656f6573657465756661666966696c666f6672667967616764676c677568616865686968726873626875687969616965697369746b616b6b6b6e6b6f6b6b6f6b2d4c61746e6b736b756b796c626c696a6c746c766d6b6d6c6d6e6d726d746e656e6c6e6f6e736f6f6d6f72706170636d706c7073707470742d5054726d726f7275736174736373636e73647369736b736c736f73717372737473767377737972746174657469746b746e74727567756b756e647572757a76656378687a75"


def card_keys() -> List[UInt8]:
    return hex_decode(CARD_KEYS_HEX)


def card_offs() -> List[Int]:
    var out: List[Int] = [
        0, 2, 4, 6, 8, 10, 13, 15, 17, 19, 22, 25, 27, 29, 32, 34,
        36, 39, 42, 44, 47, 49, 51, 53, 55, 58, 61, 63, 65, 67, 69, 71,
        73, 75, 77, 79, 82, 84, 86, 88, 90, 92, 94, 96, 98, 100, 102, 104,
        107, 109, 111, 113, 115, 117, 119, 121, 123, 125, 128, 136, 138, 140, 142, 144,
        147, 149, 151, 153, 155, 157, 159, 161, 163, 165, 167, 170, 172, 174, 176, 179,
        181, 183, 185, 190, 192, 194, 196, 199, 201, 204, 206, 208, 210, 212, 214, 216,
        218, 220, 222, 224, 227, 229, 231, 233, 235, 237, 239, 241, 243, 246, 248, 250,
        253, 255, 257,
    ]
    return out^


def card_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 2, 4, 0, 5, 0, 1, 6, 2, 7, 0, 8, 9,
        10, 0, 11, 1, 6, 12, 13, 4, 2, 14, 0, 0, 4, 0, 15, 4,
        0, 2, 4, 10, 0, 16, 4, 17, 18, 4, 2, 0, 19, 2, 8, 14,
        0, 20, 4, 4, 21, 9, 0, 0, 2, 2, 2, 0, 0, 0, 0, 4,
        22, 23, 24, 0, 0, 0, 25, 0, 4, 0, 1, 0, 0, 1, 2, 26,
        0, 27, 9, 0, 28, 29, 30, 4, 9, 0, 31, 11, 32, 0, 0, 8,
        0, 4, 4, 0, 0, 0, 1, 0, 0, 0, 0, 29, 33, 4, 0, 9,
        0, 2,
    ]
    return out^


comptime ORD_KEYS_HEX = "6173617a6265626c6f626e63616379656e66696c667267616764677568696875687969746b616b6b6b6f6b6b6f6b2d4c61746e6c696a6c6f6d6b6d726d736e656f72726f736373636e73717376746b756b756e647665637669"


def ord_keys() -> List[UInt8]:
    return hex_decode(ORD_KEYS_HEX)


def ord_offs() -> List[Int]:
    var out: List[Int] = [
        0, 2, 4, 6, 9, 11, 13, 15, 17, 20, 22, 24, 26, 28, 30, 32,
        34, 36, 38, 40, 43, 51, 54, 56, 58, 60, 62, 64, 66, 68, 70, 73,
        75, 77, 79, 81, 84, 87, 89,
    ]
    return out^


def ord_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 0, 4, 5, 6, 7, 7, 7, 8, 9, 9, 10, 7,
        11, 12, 13, 14, 14, 15, 7, 16, 14, 7, 17, 18, 7, 11, 15, 19,
        20, 21, 22, 23, 11, 7,
    ]
    return out^


@fieldwise_init
struct Operands(Copyable, ImplicitlyCopyable):
    """UTS #35 plural operands preserving exact congruences for arbitrary-length decimals."""

    var i: UInt64
    var v: UInt64
    var w: UInt64
    var f: UInt64
    var t: UInt64

    @staticmethod
    def from_u64(n: UInt64) -> Operands:
        return Operands(n, 0, 0, 0, 0)

    @staticmethod
    def from_decimal(value: Decimal) -> Operands:
        var text = value.text
        var b = text.as_bytes()
        var start = 0
        if len(b) > 0 and (b[0] == 45 or b[0] == 43):
            start = 1
        var dot = -1
        for k in range(start, len(b)):
            if b[k] == 46:
                dot = k
                break
        var raw_int = String(unsafe_from_utf8=b[start:] if dot < 0 else b[start:dot])
        var raw_frac = String("") if dot < 0 else String(unsafe_from_utf8=b[dot + 1 :])
        var int_sig = _trim_start_zeros(raw_int)
        var i: UInt64
        var n_int = int_sig.byte_length()
        if n_int == 0:
            i = 0
        elif n_int <= 19:
            i = _parse_u64(int_sig)
        else:
            # Preserve non-zero, > 1000, and exact modulo up to 1_000_000 (largest CLDR modulus).
            var tail = _parse_u64(String(unsafe_from_utf8=int_sig.as_bytes()[n_int - 6 :]))
            i = 1000000 + tail
        var v = UInt64(raw_frac.byte_length())
        var no_trailing = _trim_end_zeros(raw_frac)
        var w = UInt64(no_trailing.byte_length())
        var f = _reduce_frac_digits(raw_frac)
        var t = _reduce_frac_digits(no_trailing)
        return Operands(i, v, w, f, t)


def _trim_start_zeros(s: String) -> String:
    var b = s.as_bytes()
    var k = 0
    while k < len(b) and b[k] == 48:
        k += 1
    return String(unsafe_from_utf8=b[k:])


def _trim_end_zeros(s: String) -> String:
    var b = s.as_bytes()
    var k = len(b)
    while k > 0 and b[k - 1] == 48:
        k -= 1
    return String(unsafe_from_utf8=b[:k])


def _parse_u64(s: String) -> UInt64:
    var out: UInt64 = 0
    for c in s.as_bytes():
        out = out * 10 + UInt64(c - 48)
    return out


def _reduce_frac_digits(digits: String) -> UInt64:
    var sig = _trim_start_zeros(digits)
    var n = sig.byte_length()
    if n == 0:
        return 0
    if n <= 19:
        return _parse_u64(sig)
    # Largest CLDR direct/modulo test on f and t is % 100 (and != 0, == 1).
    var tail = _parse_u64(String(unsafe_from_utf8=sig.as_bytes()[n - 2 :]))
    return 1000 + tail


def resolve_cardinal(locale: LocaleId) -> Int:
    var keys = card_keys()
    var offs = card_offs()
    var vals = List[UInt8]()
    for v in card_vals():
        vals.append(UInt8(v))
    for tag in plural_fallback_chain(locale):
        var found = lookup_packed(keys, offs, vals, List[UInt8](tag.as_bytes()))
        if found:
            return Int(found.value())
    return ROOT_CARD


def resolve_ordinal(locale: LocaleId) -> Int:
    var keys = ord_keys()
    var offs = ord_offs()
    var vals = List[UInt8]()
    for v in ord_vals():
        vals.append(UInt8(v))
    for tag in plural_fallback_chain(locale):
        var found = lookup_packed(keys, offs, vals, List[UInt8](tag.as_bytes()))
        if found:
            return Int(found.value())
    return ROOT_ORD


def eval_cardinal(rule: Int, o: Operands) -> Int:
    if rule == 0 and (o.w == 0 and o.i == 1):
        return PLURAL_ONE
    if rule == 1 and (o.w == 0 and ((o.i >= 0 and o.i <= 1))):
        return PLURAL_ONE
    if rule == 2 and (o.i == 0 or (o.w == 0 and o.i == 1)):
        return PLURAL_ONE
    if rule == 3:
        if o.w == 0 and o.i == 0:
            return PLURAL_ZERO
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if o.w == 0 and ((o.i % 100 >= 3 and o.i % 100 <= 10)):
            return PLURAL_FEW
        if o.w == 0 and ((o.i % 100 >= 11 and o.i % 100 <= 99)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 4 and (o.i == 1 and o.v == 0):
        return PLURAL_ONE
    if rule == 5:
        if (o.w == 0 and o.i % 10 == 1) and (o.w != 0 or o.i % 100 != 11):
            return PLURAL_ONE
        if (o.w == 0 and ((o.i % 10 >= 2 and o.i % 10 <= 4))) and (o.w != 0 or (not ((o.i % 100 >= 12 and o.i % 100 <= 14)))):
            return PLURAL_FEW
        if (o.w == 0 and o.i % 10 == 0) or (o.w == 0 and ((o.i % 10 >= 5 and o.i % 10 <= 9))) or (o.w == 0 and ((o.i % 100 >= 11 and o.i % 100 <= 14))):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 6:
        if o.w == 0 and o.i == 0:
            return PLURAL_ZERO
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        return PLURAL_OTHER
    if rule == 7:
        if (o.w == 0 and o.i % 10 == 1) and (o.w != 0 or (not (o.i % 100 == 11 or o.i % 100 == 71 or o.i % 100 == 91))):
            return PLURAL_ONE
        if (o.w == 0 and o.i % 10 == 2) and (o.w != 0 or (not (o.i % 100 == 12 or o.i % 100 == 72 or o.i % 100 == 92))):
            return PLURAL_TWO
        if (o.w == 0 and ((o.i % 10 >= 3 and o.i % 10 <= 4) or o.i % 10 == 9)) and (o.w != 0 or (not ((o.i % 100 >= 10 and o.i % 100 <= 19) or (o.i % 100 >= 70 and o.i % 100 <= 79) or (o.i % 100 >= 90 and o.i % 100 <= 99)))):
            return PLURAL_FEW
        if (o.w != 0 or o.i != 0) and (o.w == 0 and o.i % 1000000 == 0):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 8:
        if o.v == 0 and o.i % 10 == 1 and o.i % 100 != 11 or o.f % 10 == 1 and o.f % 100 != 11:
            return PLURAL_ONE
        if o.v == 0 and ((o.i % 10 >= 2 and o.i % 10 <= 4)) and (not ((o.i % 100 >= 12 and o.i % 100 <= 14))) or ((o.f % 10 >= 2 and o.f % 10 <= 4)) and (not ((o.f % 100 >= 12 and o.f % 100 <= 14))):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 9:
        if o.i == 1 and o.v == 0:
            return PLURAL_ONE
        if o.i != 0 and o.i % 1000000 == 0 and o.v == 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 10 and (o.v == 0 and ((o.i >= 1 and o.i <= 3)) or o.v == 0 and (not (o.i % 10 == 4 or o.i % 10 == 6 or o.i % 10 == 9)) or o.v != 0 and (not (o.f % 10 == 4 or o.f % 10 == 6 or o.f % 10 == 9))):
        return PLURAL_ONE
    if rule == 11:
        if o.i == 1 and o.v == 0:
            return PLURAL_ONE
        if ((o.i >= 2 and o.i <= 4)) and o.v == 0:
            return PLURAL_FEW
        if o.v != 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 12:
        if o.w == 0 and o.i == 0:
            return PLURAL_ZERO
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if o.w == 0 and o.i == 3:
            return PLURAL_FEW
        if o.w == 0 and o.i == 6:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 13 and ((o.w == 0 and o.i == 1) or o.t != 0 and (o.i == 0 or o.i == 1)):
        return PLURAL_ONE
    if rule == 14:
        if o.v == 0 and o.i % 100 == 1 or o.f % 100 == 1:
            return PLURAL_ONE
        if o.v == 0 and o.i % 100 == 2 or o.f % 100 == 2:
            return PLURAL_TWO
        if o.v == 0 and ((o.i % 100 >= 3 and o.i % 100 <= 4)) or ((o.f % 100 >= 3 and o.f % 100 <= 4)):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 15:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.i != 0 and o.i % 1000000 == 0 and o.v == 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 16:
        if (o.i == 0 or o.i == 1):
            return PLURAL_ONE
        if o.i != 0 and o.i % 1000000 == 0 and o.v == 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 17:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if o.w == 0 and ((o.i >= 3 and o.i <= 6)):
            return PLURAL_FEW
        if o.w == 0 and ((o.i >= 7 and o.i <= 10)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 18:
        if o.w == 0 and (o.i == 1 or o.i == 11):
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 12):
            return PLURAL_TWO
        if o.w == 0 and ((o.i >= 3 and o.i <= 10) or (o.i >= 13 and o.i <= 19)):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 19:
        if o.i == 1 and o.v == 0 or o.i == 0 and o.v != 0:
            return PLURAL_ONE
        if o.i == 2 and o.v == 0:
            return PLURAL_TWO
        return PLURAL_OTHER
    if rule == 20 and ((o.i == 0 or o.i == 1)):
        return PLURAL_ONE
    if rule == 21 and (o.t == 0 and o.i % 10 == 1 and o.i % 100 != 11 or o.t % 10 == 1 and o.t % 100 != 11):
        return PLURAL_ONE
    if rule == 22:
        if (o.w == 0 and o.i % 10 == 1) and (o.w != 0 or (not ((o.i % 100 >= 11 and o.i % 100 <= 19)))):
            return PLURAL_ONE
        if (o.w == 0 and ((o.i % 10 >= 2 and o.i % 10 <= 9))) and (o.w != 0 or (not ((o.i % 100 >= 11 and o.i % 100 <= 19)))):
            return PLURAL_FEW
        if o.f != 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 23:
        if (o.w == 0 and o.i % 10 == 0) or (o.w == 0 and ((o.i % 100 >= 11 and o.i % 100 <= 19))) or o.v == 2 and ((o.f % 100 >= 11 and o.f % 100 <= 19)):
            return PLURAL_ZERO
        if (o.w == 0 and o.i % 10 == 1) and (o.w != 0 or o.i % 100 != 11) or o.v == 2 and o.f % 10 == 1 and o.f % 100 != 11 or o.v != 2 and o.f % 10 == 1:
            return PLURAL_ONE
        return PLURAL_OTHER
    if rule == 24 and (o.v == 0 and o.i % 10 == 1 and o.i % 100 != 11 or o.f % 10 == 1 and o.f % 100 != 11):
        return PLURAL_ONE
    if rule == 25:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if (o.w == 0 and o.i == 0) or (o.w == 0 and ((o.i % 100 >= 3 and o.i % 100 <= 10))):
            return PLURAL_FEW
        if o.w == 0 and ((o.i % 100 >= 11 and o.i % 100 <= 19)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 26:
        if o.i == 1 and o.v == 0:
            return PLURAL_ONE
        if o.v == 0 and ((o.i % 10 >= 2 and o.i % 10 <= 4)) and (not ((o.i % 100 >= 12 and o.i % 100 <= 14))):
            return PLURAL_FEW
        if o.v == 0 and o.i != 1 and ((o.i % 10 >= 0 and o.i % 10 <= 1)) or o.v == 0 and ((o.i % 10 >= 5 and o.i % 10 <= 9)) or o.v == 0 and ((o.i % 100 >= 12 and o.i % 100 <= 14)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 27:
        if ((o.i >= 0 and o.i <= 1)):
            return PLURAL_ONE
        if o.i != 0 and o.i % 1000000 == 0 and o.v == 0:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 28:
        if o.i == 1 and o.v == 0:
            return PLURAL_ONE
        if o.v != 0 or (o.w == 0 and o.i == 0) or (o.w != 0 or o.i != 1) and (o.w == 0 and ((o.i % 100 >= 1 and o.i % 100 <= 19))):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 29:
        if o.v == 0 and o.i % 10 == 1 and o.i % 100 != 11:
            return PLURAL_ONE
        if o.v == 0 and ((o.i % 10 >= 2 and o.i % 10 <= 4)) and (not ((o.i % 100 >= 12 and o.i % 100 <= 14))):
            return PLURAL_FEW
        if o.v == 0 and o.i % 10 == 0 or o.v == 0 and ((o.i % 10 >= 5 and o.i % 10 <= 9)) or o.v == 0 and ((o.i % 100 >= 11 and o.i % 100 <= 14)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 30:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        return PLURAL_OTHER
    if rule == 31 and ((o.w == 0 and (o.i == 0 or o.i == 1)) or o.i == 0 and o.f == 1):
        return PLURAL_ONE
    if rule == 32:
        if o.v == 0 and o.i % 100 == 1:
            return PLURAL_ONE
        if o.v == 0 and o.i % 100 == 2:
            return PLURAL_TWO
        if o.v == 0 and ((o.i % 100 >= 3 and o.i % 100 <= 4)) or o.v != 0:
            return PLURAL_FEW
        return PLURAL_OTHER
    return PLURAL_OTHER


def eval_ordinal(rule: Int, o: Operands) -> Int:
    if rule == 0:
        if o.w == 0 and (o.i == 1 or o.i == 5 or (o.i >= 7 and o.i <= 10)):
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 3):
            return PLURAL_TWO
        if o.w == 0 and o.i == 4:
            return PLURAL_FEW
        if o.w == 0 and o.i == 6:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 1:
        if (o.i % 10 == 1 or o.i % 10 == 2 or o.i % 10 == 5 or o.i % 10 == 7 or o.i % 10 == 8) or (o.i % 100 == 20 or o.i % 100 == 50 or o.i % 100 == 70 or o.i % 100 == 80):
            return PLURAL_ONE
        if (o.i % 10 == 3 or o.i % 10 == 4) or (o.i % 1000 == 100 or o.i % 1000 == 200 or o.i % 1000 == 300 or o.i % 1000 == 400 or o.i % 1000 == 500 or o.i % 1000 == 600 or o.i % 1000 == 700 or o.i % 1000 == 800 or o.i % 1000 == 900):
            return PLURAL_FEW
        if o.i == 0 or o.i % 10 == 6 or (o.i % 100 == 40 or o.i % 100 == 60 or o.i % 100 == 90):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 2 and ((o.w == 0 and (o.i % 10 == 2 or o.i % 10 == 3)) and (o.w != 0 or (not (o.i % 100 == 12 or o.i % 100 == 13)))):
        return PLURAL_FEW
    if rule == 3:
        if o.i == 0:
            return PLURAL_ZERO
        if o.i == 1:
            return PLURAL_ONE
        if ((o.i >= 2 and o.i <= 6)):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 4:
        if o.w == 0 and (o.i == 1 or o.i == 3):
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if o.w == 0 and o.i == 4:
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 5:
        if o.w == 0 and (o.i == 0 or (o.i >= 7 and o.i <= 9)):
            return PLURAL_ZERO
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and o.i == 2:
            return PLURAL_TWO
        if o.w == 0 and (o.i == 3 or o.i == 4):
            return PLURAL_FEW
        if o.w == 0 and (o.i == 5 or o.i == 6):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 6:
        if (o.w == 0 and o.i % 10 == 1) and (o.w != 0 or o.i % 100 != 11):
            return PLURAL_ONE
        if (o.w == 0 and o.i % 10 == 2) and (o.w != 0 or o.i % 100 != 12):
            return PLURAL_TWO
        if (o.w == 0 and o.i % 10 == 3) and (o.w != 0 or o.i % 100 != 13):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 7 and (o.w == 0 and o.i == 1):
        return PLURAL_ONE
    if rule == 8:
        if o.w == 0 and (o.i == 1 or o.i == 11):
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 12):
            return PLURAL_TWO
        if o.w == 0 and (o.i == 3 or o.i == 13):
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 9:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 3):
            return PLURAL_TWO
        if o.w == 0 and o.i == 4:
            return PLURAL_FEW
        if o.w == 0 and o.i == 6:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 10 and (o.w == 0 and (o.i == 1 or o.i == 5)):
        return PLURAL_ONE
    if rule == 11 and (o.w == 0 and (o.i == 11 or o.i == 8 or o.i == 80 or o.i == 800)):
        return PLURAL_MANY
    if rule == 12:
        if o.i == 1:
            return PLURAL_ONE
        if o.i == 0 or ((o.i % 100 >= 2 and o.i % 100 <= 20) or o.i % 100 == 40 or o.i % 100 == 60 or o.i % 100 == 80):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 13 and ((o.w == 0 and o.i % 10 == 6) or (o.w == 0 and o.i % 10 == 9) or (o.w == 0 and o.i % 10 == 0) and (o.w != 0 or o.i != 0)):
        return PLURAL_MANY
    if rule == 14:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 3):
            return PLURAL_TWO
        if o.w == 0 and o.i == 4:
            return PLURAL_FEW
        return PLURAL_OTHER
    if rule == 15 and (o.w == 0 and (o.i == 11 or o.i == 8 or (o.i >= 80 and o.i <= 89) or (o.i >= 800 and o.i <= 899))):
        return PLURAL_MANY
    if rule == 16:
        if o.i % 10 == 1 and o.i % 100 != 11:
            return PLURAL_ONE
        if o.i % 10 == 2 and o.i % 100 != 12:
            return PLURAL_TWO
        if (o.i % 10 == 7 or o.i % 10 == 8) and (not (o.i % 100 == 17 or o.i % 100 == 18)):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 17 and (o.w == 0 and ((o.i >= 1 and o.i <= 4))):
        return PLURAL_ONE
    if rule == 18:
        if o.w == 0 and (o.i == 1 or o.i == 5 or (o.i >= 7 and o.i <= 9)):
            return PLURAL_ONE
        if o.w == 0 and (o.i == 2 or o.i == 3):
            return PLURAL_TWO
        if o.w == 0 and o.i == 4:
            return PLURAL_FEW
        if o.w == 0 and o.i == 6:
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 19:
        if o.w == 0 and o.i == 1:
            return PLURAL_ONE
        if (o.w == 0 and o.i % 10 == 4) and (o.w != 0 or o.i % 100 != 14):
            return PLURAL_MANY
        return PLURAL_OTHER
    if rule == 20 and ((o.w == 0 and (o.i % 10 == 1 or o.i % 10 == 2)) and (o.w != 0 or (not (o.i % 100 == 11 or o.i % 100 == 12)))):
        return PLURAL_ONE
    if rule == 21 and ((o.w == 0 and (o.i % 10 == 6 or o.i % 10 == 9)) or (o.w == 0 and o.i == 10)):
        return PLURAL_FEW
    if rule == 22 and ((o.w == 0 and o.i % 10 == 3) and (o.w != 0 or o.i % 100 != 13)):
        return PLURAL_FEW
    return PLURAL_OTHER


