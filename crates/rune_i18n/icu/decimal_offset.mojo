# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/icu/decimal_offset.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Arbitrary-precision integer offset subtraction for ICU `plural`/`selectordinal` decimal operands.

Port notes: digit arithmetic is done on bytes as upstream, so no fractional digit count overflows.
Rust `Option` becomes `Optional[Decimal]`. Rust `trim` (Unicode whitespace) becomes `strip()`, which
only strips ASCII whitespace. The `u64` parse of the integer part is replaced by a byte fold: the
integer part is always below `offset` on that branch, so it fits `UInt64`.
"""

from rune_i18n.decimal import Decimal


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _slice(bs: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(bs[i])
    return out^


def _text(bs: List[UInt8]) -> String:
    return String(unsafe_from_utf8=bs)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _trim_leading_zeros(s: String) -> String:
    var bs = _bytes_of(s)
    var i = 0
    while i < len(bs) and bs[i] == 48:
        i += 1
    if i == len(bs):
        return String("0")
    return _text(_slice(bs, i, len(bs)))


def _cmp_digits(a: String, b: String) -> Int:
    var x = _trim_leading_zeros(a)
    var y = _trim_leading_zeros(b)
    var lx = x.byte_length()
    var ly = y.byte_length()
    if lx < ly:
        return -1
    if lx > ly:
        return 1
    if x == y:
        return 0
    if x < y:
        return -1
    return 1


def _add_digits(a: String, b: String) -> String:
    var ab = _bytes_of(a)
    var bb = _bytes_of(b)
    var out = List[UInt8]()
    var i = len(ab)
    var j = len(bb)
    var carry: UInt8 = 0
    while i > 0 or j > 0 or carry > 0:
        var da: UInt8 = 0
        if i > 0:
            i -= 1
            da = ab[i] - 48
        var db: UInt8 = 0
        if j > 0:
            j -= 1
            db = bb[j] - 48
        var s = da + db + carry
        out.append(48 + s % 10)
        carry = s / 10
    out.reverse()
    return _text(out)


def _sub_digits(a: String, b: String) -> String:
    var ab = _bytes_of(a)
    var bb = _bytes_of(b)
    var out = List[UInt8]()
    var i = len(ab)
    var j = len(bb)
    var borrow = 0
    while i > 0:
        i -= 1
        var da = Int(ab[i]) - 48
        var db = 0
        if j > 0:
            j -= 1
            db = Int(bb[j]) - 48
        var diff = da - db - borrow
        if diff < 0:
            diff += 10
            borrow = 1
        else:
            borrow = 0
        out.append(UInt8(48 + diff))
    while len(out) > 1 and out[len(out) - 1] == 48:
        _ = out.pop()
    out.reverse()
    return _text(out)


def _ten_complement_digits(frac: List[UInt8]) -> String:
    var n = len(frac)
    var out = List[UInt8]()
    for _ in range(n):
        out.append(48)
    var seen_nonzero = False
    var idx = n - 1
    while idx >= 0:
        var d = frac[idx] - 48
        if not seen_nonzero:
            if d != 0:
                seen_nonzero = True
                out[idx] = 48 + (10 - d)
        else:
            out[idx] = 48 + (9 - d)
        idx -= 1
    return _text(out)


def subtract_decimal_offset(text: String, offset: UInt64) -> Optional[Decimal]:
    """Subtracts `offset` from the decimal text `text`, keeping visible fraction digits."""
    var tb = _bytes_of(String(text.strip()))
    var neg = False
    var start = 0
    if len(tb) > 0 and tb[0] == 45:
        neg = True
        start = 1
    elif len(tb) > 0 and tb[0] == 43:
        start = 1
    var rest = _slice(tb, start, len(tb))
    if len(rest) == 0:
        return None
    for b in rest:
        if b == 101 or b == 69:
            return None

    var dot = -1
    for i in range(len(rest)):
        if rest[i] == 46:
            dot = i
            break
    var int_bytes = rest.copy()
    var frac = List[UInt8]()
    if dot >= 0:
        int_bytes = _slice(rest, 0, dot)
        frac = _slice(rest, dot + 1, len(rest))
    if len(int_bytes) == 0:
        return None
    for b in int_bytes:
        if not _is_digit(b):
            return None
    for b in frac:
        if not _is_digit(b):
            return None

    var int_str = _text(int_bytes)
    var int_norm = _trim_leading_zeros(int_str)
    var has_nonzero_frac = False
    for b in frac:
        if b != 48:
            has_nonzero_frac = True
    if int_norm == "0" and not has_nonzero_frac:
        neg = False
    var off_str = String(offset)

    var out_neg: Bool
    var out_int: String
    var out_frac: String
    if neg:
        out_neg = True
        out_int = _add_digits(int_norm, off_str)
        out_frac = _text(frac)
    elif _cmp_digits(int_norm, off_str) >= 0:
        out_neg = False
        out_int = _sub_digits(int_norm, off_str)
        out_frac = _text(frac)
    else:
        var int_val: UInt64 = 0
        for b in _bytes_of(int_norm):
            int_val = int_val * 10 + UInt64(b - 48)
        var diff_int = offset - int_val
        out_neg = True
        if not has_nonzero_frac:
            out_int = String(diff_int)
            out_frac = _text(frac)
        else:
            out_int = String(diff_int - 1)
            out_frac = _ten_complement_digits(frac)

    var rendered = String("-") if out_neg else String("")
    rendered += out_int
    if out_frac.byte_length() > 0:
        rendered += "." + out_frac
    try:
        return Decimal.try_from_str(rendered)
    except:
        return None
