# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/check.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unicode case folding helpers matching Rust `char::to_lowercase/to_uppercase`, `str::to_lowercase`
(final sigma) and `char::is_uppercase/is_lowercase`, backed by tables generated from Rust's std."""

from rune_hunspell.hunspell_case_tables import (
    FAST_BITS_LIMIT,
    FAST_MAP_LIMIT,
    LOWER_BITS,
    LOWER_DIRECT,
    UPPER_BITS,
    UPPER_DIRECT,
    LOWER_MAP,
    LOWER_RANGES,
    N_LOWER_MAP,
    N_LOWER_RANGES,
    N_SIGMA_CASED_RANGES,
    N_SIGMA_IGNORABLE_RANGES,
    N_UPPER_MAP,
    N_UPPER_RANGES,
    SIGMA_CASED_RANGES,
    SIGMA_IGNORABLE_RANGES,
    UPPER_MAP,
    UPPER_RANGES,
)
from rune_hunspell.hunspell_util import SV, Buf, utf8_len



enum CaseKind(Copyable, ImplicitlyCopyable, Equatable):
    """Capitalization pattern of a checked word."""

    case Lower
    case InitCap
    case AllCap
    case Mixed


@always_inline
def _hexv(c: UInt8) -> UInt32:
    return UInt32((c & 0xF) + 9 * (c >> 6))


@always_inline
def _rd32[o: ImmOrigin](t: Span[UInt8, o], idx: Int) -> UInt32:
    """Reads the `idx`-th little-endian u32 of a hex table."""
    var base = idx * 8
    var v: UInt32 = 0
    for k in range(4):
        var p = base + (3 - k) * 2
        v = (v << 8) | (_hexv(t[p]) << 4) | _hexv(t[p + 1])
    return v


def _in_ranges[o: ImmOrigin](t: Span[UInt8, o], n_words: Int, cp: UInt32) -> Bool:
    """True if `cp` lies in one of the sorted inclusive `(lo, hi)` pairs."""
    var n = n_words // 2
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var a = _rd32(t, 2 * mid)
        var b = _rd32(t, 2 * mid + 1)
        if cp < a:
            hi = mid
        elif cp > b:
            lo = mid + 1
        else:
            return True
    return False


@always_inline
def _bit_test[o: ImmOrigin](t: Span[UInt8, o], cp: UInt32) -> Bool:
    """Bit `cp - 0x80` of a hex bitset (two hex digits per byte, bit 0 = lowest code point)."""
    var i = Int(cp) - 0x80
    var p = (i >> 3) * 2
    var byte = (_hexv(t[p]) << 4) | _hexv(t[p + 1])
    return ((byte >> UInt32(i & 7)) & 1) != 0


@always_inline
def is_uppercase_cp(cp: UInt32) -> Bool:
    if cp < 0x80:
        return cp >= 65 and cp <= 90
    if cp < UInt32(FAST_BITS_LIMIT):
        return _bit_test(UPPER_BITS.as_bytes(), cp)
    return _in_ranges(UPPER_RANGES.as_bytes(), N_UPPER_RANGES, cp)


@always_inline
def is_lowercase_cp(cp: UInt32) -> Bool:
    if cp < 0x80:
        return cp >= 97 and cp <= 122
    if cp < UInt32(FAST_BITS_LIMIT):
        return _bit_test(LOWER_BITS.as_bytes(), cp)
    return _in_ranges(LOWER_RANGES.as_bytes(), N_LOWER_RANGES, cp)


def _sigma_ignorable(cp: UInt32) -> Bool:
    return _in_ranges(SIGMA_IGNORABLE_RANGES.as_bytes(), N_SIGMA_IGNORABLE_RANGES, cp)


def _sigma_cased(cp: UInt32) -> Bool:
    """`Cased` for a character that is not `Case_Ignorable`."""
    return _in_ranges(SIGMA_CASED_RANGES.as_bytes(), N_SIGMA_CASED_RANGES, cp)


struct CaseMap(Copyable, ImplicitlyCopyable):
    """Up to three scalars produced by one `char::to_lowercase()` / `to_uppercase()`."""

    var n: Int
    var c0: UInt32
    var c1: UInt32
    var c2: UInt32

    def __init__(out self, n: Int, c0: UInt32, c1: UInt32, c2: UInt32):
        self.n = n
        self.c0 = c0
        self.c1 = c1
        self.c2 = c2

    @always_inline
    def get(self, i: Int) -> UInt32:
        if i == 0:
            return self.c0
        if i == 1:
            return self.c1
        return self.c2


def _map_lookup[o: ImmOrigin](t: Span[UInt8, o], n_words: Int, cp: UInt32) -> CaseMap:
    var n = n_words // 4
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var k = _rd32(t, 4 * mid)
        if k == cp:
            var c0 = _rd32(t, 4 * mid + 1)
            var c1 = _rd32(t, 4 * mid + 2)
            var c2 = _rd32(t, 4 * mid + 3)
            var cnt = 1
            if c1 != 0:
                cnt = 2
            if c2 != 0:
                cnt = 3
            return CaseMap(cnt, c0, c1, c2)
        if k < cp:
            lo = mid + 1
        else:
            hi = mid
    return CaseMap(1, cp, 0, 0)


@always_inline
def lower_map(cp: UInt32) -> CaseMap:
    """`char::to_lowercase`."""
    if cp < 0x80:
        if cp >= 65 and cp <= 90:
            return CaseMap(1, cp + 32, 0, 0)
        return CaseMap(1, cp, 0, 0)
    if cp < UInt32(FAST_MAP_LIMIT):
        var v = _rd32(LOWER_DIRECT.as_bytes(), Int(cp) - 0x80)
        if v != 0xFFFFFFFF:
            return CaseMap(1, v, 0, 0)
    return _map_lookup(LOWER_MAP.as_bytes(), N_LOWER_MAP, cp)


@always_inline
def upper_map(cp: UInt32) -> CaseMap:
    """`char::to_uppercase`."""
    if cp < 0x80:
        if cp >= 97 and cp <= 122:
            return CaseMap(1, cp - 32, 0, 0)
        return CaseMap(1, cp, 0, 0)
    if cp < UInt32(FAST_MAP_LIMIT):
        var v = _rd32(UPPER_DIRECT.as_bytes(), Int(cp) - 0x80)
        if v != 0xFFFFFFFF:
            return CaseMap(1, v, 0, 0)
    return _map_lookup(UPPER_MAP.as_bytes(), N_UPPER_MAP, cp)


def classify_case(word: SV) -> CaseKind:
    """Classifies the capitalization shape of `word`."""
    var has_upper = False
    var has_lower = False
    var first_upper = False
    var later_upper = False
    var i = 0
    var idx = 0
    while i < word.n:
        var b0 = word.at(i)
        var ch = word.cp_at(i)
        if is_uppercase_cp(ch):
            has_upper = True
            if idx == 0:
                first_upper = True
            else:
                later_upper = True
        elif is_lowercase_cp(ch):
            has_lower = True
        i += utf8_len(b0)
        idx += 1
    if not has_upper:
        return CaseKind.Lower
    if not has_lower:
        return CaseKind.AllCap
    if first_upper and not later_upper:
        return CaseKind.InitCap
    return CaseKind.Mixed


def push_map(mut out: Buf, m: CaseMap):
    for k in range(m.n):
        out.push_cp(m.get(k))


def to_title_case_into(word: SV, mut out: Buf):
    """Writes `word` in title case (first scalar uppercased, remainder lowercased) into `out`."""
    out.clear()
    if word.n == 0:
        return
    var first_len = utf8_len(word.at(0))
    push_map(out, upper_map(word.cp_at(0)))
    var i = first_len
    while i < word.n:
        var b0 = word.at(i)
        if b0 < 0x80:
            out.push_byte(b0 + 32 if (b0 >= 65 and b0 <= 90) else b0)
            i += 1
        else:
            push_map(out, lower_map(word.cp_at(i)))
            i += utf8_len(b0)


def to_title_case(word: SV) -> Buf:
    var out = Buf()
    to_title_case_into(word, out)
    return out^


def str_to_lowercase_into(word: SV, mut out: Buf):
    """`str::to_lowercase`, including the final-sigma rule. Appends to `out` (does not clear)."""
    var i = 0
    while i < word.n:
        var b0 = word.at(i)
        if b0 < 0x80:
            out.push_byte(b0 + 32 if (b0 >= 65 and b0 <= 90) else b0)
            i += 1
            continue
        var ch = word.cp_at(i)
        if ch == 0x3A3:
            var before = _case_ignorable_then_cased_rev(word, i)
            var after = _case_ignorable_then_cased_fwd(word, i + 2)
            out.push_cp(UInt32(0x3C2) if (before and not after) else UInt32(0x3C3))
        else:
            push_map(out, lower_map(ch))
        i += utf8_len(b0)


def _case_ignorable_then_cased_rev(word: SV, end: Int) -> Bool:
    var e = end
    while e > 0:
        var s = word.prev_start(e)
        var ch = word.cp_at(s)
        e = s
        if _sigma_ignorable(ch):
            continue
        return _sigma_cased(ch)
    return False


def _case_ignorable_then_cased_fwd(word: SV, start: Int) -> Bool:
    var i = start
    while i < word.n:
        var ch = word.cp_at(i)
        i += utf8_len(word.at(i))
        if _sigma_ignorable(ch):
            continue
        return _sigma_cased(ch)
    return False


def to_lowercase_into(word: SV, mut out: Buf):
    """Writes `word` in lowercase into `out`, matching `str::to_lowercase` (including final `'Σ'`)."""
    out.clear()
    if word.is_ascii():
        for i in range(word.n):
            var b = word.at(i)
            out.push_byte(b + 32 if (b >= 65 and b <= 90) else b)
        return
    var has_sigma = False
    var i = 0
    while i < word.n:
        var b0 = word.at(i)
        if b0 == 0xCE and i + 1 < word.n and word.at(i + 1) == 0xA3:
            has_sigma = True
            break
        i += utf8_len(b0)
    if has_sigma:
        str_to_lowercase_into(word, out)
        return
    i = 0
    while i < word.n:
        var b0 = word.at(i)
        if b0 < 0x80:
            out.push_byte(b0 + 32 if (b0 >= 65 and b0 <= 90) else b0)
            i += 1
        else:
            push_map(out, lower_map(word.cp_at(i)))
            i += utf8_len(b0)


def to_lowercase_str(word: SV) -> Buf:
    """`str::to_lowercase()`."""
    var out = Buf()
    str_to_lowercase_into(word, out)
    return out^


def to_uppercase_into(word: SV, mut out: Buf):
    """Writes `word` in uppercase into `out`, matching `str::to_uppercase`."""
    out.clear()
    var i = 0
    while i < word.n:
        var b0 = word.at(i)
        if b0 < 0x80:
            out.push_byte(b0 - 32 if (b0 >= 97 and b0 <= 122) else b0)
            i += 1
        else:
            push_map(out, upper_map(word.cp_at(i)))
            i += utf8_len(b0)


def to_uppercase_str(word: SV) -> Buf:
    var out = Buf()
    to_uppercase_into(word, out)
    return out^


def push_upper_key(word: SV, mut out: Buf):
    """Appends the canonical uppercase fold of `word` (`to_lowercase` then `to_uppercase`) to `out`."""
    if word.is_ascii():
        for i in range(word.n):
            var b = word.at(i)
            out.push_byte(b - 32 if (b >= 97 and b <= 122) else b)
        return
    var i = 0
    while i < word.n:
        var ch = word.cp_at(i)
        var lm = lower_map(ch)
        for k in range(lm.n):
            push_map(out, upper_map(lm.get(k)))
        i += utf8_len(word.at(i))


def to_upper_key(word: SV) -> Buf:
    var out = Buf()
    push_upper_key(word, out)
    return out^
