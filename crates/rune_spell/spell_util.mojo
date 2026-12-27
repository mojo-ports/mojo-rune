# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text helpers standing in for Rust `str`/`char` methods the spell crate leans on: byte ranges,
`split_whitespace`, `char::is_alphabetic`, `str::hash` (FxHasher) and lossless slicing."""

from rune_alloc.alloc_hash import FxHasher
from rune_hunspell.hunspell_util import SV
from rune_spell.spell_alpha_tables import ALPHA_RANGES, N_ALPHA_RANGES


@fieldwise_init
struct ByteRange(Copyable, ImplicitlyCopyable, Equatable):
    """A `(start, end)` byte range in a text (Rust `(usize, usize)`)."""

    var a: Int
    var b: Int

    def __eq__(self, o: ByteRange) -> Bool:
        return self.a == o.a and self.b == o.b

    def __ne__(self, o: ByteRange) -> Bool:
        return not (self == o)


def ranges_eq(a: List[ByteRange], b: List[ByteRange]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def slice_str(s: String, a: Int, b: Int) -> String:
    """`&s[a..b]` as an owned `String`."""
    return String(unsafe_from_utf8=s.as_bytes()[a:b])


def str_eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        var p = x[i]
        var q = y[i]
        if p >= 65 and p <= 90:
            p += 32
        if q >= 65 and q <= 90:
            q += 32
        if p != q:
            return False
    return True


def str_lt(a: String, b: String) -> Bool:
    """Bytewise `a < b` (Rust `str` ordering)."""
    return SV.of(a).lt(SV.of(b))


def is_whitespace_cp(c: UInt32) -> Bool:
    """Rust `char::is_whitespace` (Unicode `White_Space`)."""
    if c <= 0x20:
        return c == 0x20 or (c >= 9 and c <= 13)
    if c < 0x85:
        return False
    return (
        c == 0x85
        or c == 0xA0
        or c == 0x1680
        or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028
        or c == 0x2029
        or c == 0x202F
        or c == 0x205F
        or c == 0x3000
    )


def _hex6(t: Span[UInt8, _], at: Int) -> UInt32:
    var v: UInt32 = 0
    for i in range(6):
        var c = t[at + i]
        var d: UInt32
        if c >= 97:
            d = UInt32(c - 97 + 10)
        else:
            d = UInt32(c - 48)
        v = (v << 4) | d
    return v


def is_alphabetic_cp(c: UInt32) -> Bool:
    """Rust `char::is_alphabetic` (Unicode `Alphabetic`)."""
    if c < 0x80:
        return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
    var t = ALPHA_RANGES.as_bytes()
    var lo = 0
    var hi = N_ALPHA_RANGES
    while lo < hi:
        var mid = (lo + hi) // 2
        var first = _hex6(t, mid * 12)
        var last = _hex6(t, mid * 12 + 6)
        if c < first:
            hi = mid
        elif c > last:
            lo = mid + 1
        else:
            return True
    return False


def split_whitespace(s: String) -> List[ByteRange]:
    """Byte ranges of `s.split_whitespace()` tokens."""
    return split_whitespace_in(s, 0, s.byte_length())


def split_whitespace_in(s: String, lo: Int, hi: Int) -> List[ByteRange]:
    """`s[lo..hi].split_whitespace()` token ranges, offsets relative to `lo`."""
    var out = List[ByteRange]()
    var b = s.as_bytes()
    var i = lo
    var start = -1
    while i < hi:
        var c = b[i]
        var ws: Bool
        var l = 1
        if c < 0x80:
            ws = c == 0x20 or (c >= 9 and c <= 13)
        else:
            var cp: UInt32
            if c >= 0xF0:
                l = 4
                cp = (UInt32(c & 7) << 18) | (UInt32(b[i + 1] & 0x3F) << 12) | (UInt32(b[i + 2] & 0x3F) << 6) | UInt32(b[i + 3] & 0x3F)
            elif c >= 0xE0:
                l = 3
                cp = (UInt32(c & 15) << 12) | (UInt32(b[i + 1] & 0x3F) << 6) | UInt32(b[i + 2] & 0x3F)
            else:
                l = 2
                cp = (UInt32(c & 31) << 6) | UInt32(b[i + 1] & 0x3F)
            ws = is_whitespace_cp(cp)
        if ws:
            if start >= 0:
                out.append(ByteRange(start - lo, i - lo))
                start = -1
        elif start < 0:
            start = i
        i += l
    if start >= 0:
        out.append(ByteRange(start - lo, hi - lo))
    return out^


def is_checkable_range(s: String, a: Int, e: Int) -> Bool:
    """At least two alphabetic characters in `s[a..e]` (allocation-free `is_checkable_token`)."""
    var b = s.as_bytes()
    var n = 0
    var i = a
    while i < e:
        var c = b[i]
        if c < 0x80:
            if (c >= 65 and c <= 90) or (c >= 97 and c <= 122):
                n += 1
                if n >= 2:
                    return True
            i += 1
        else:
            var cp: UInt32
            var l: Int
            if c >= 0xF0:
                l = 4
                cp = (UInt32(c & 7) << 18) | (UInt32(b[i + 1] & 0x3F) << 12) | (UInt32(b[i + 2] & 0x3F) << 6) | UInt32(b[i + 3] & 0x3F)
            elif c >= 0xE0:
                l = 3
                cp = (UInt32(c & 15) << 12) | (UInt32(b[i + 1] & 0x3F) << 6) | UInt32(b[i + 2] & 0x3F)
            else:
                l = 2
                cp = (UInt32(c & 31) << 6) | UInt32(b[i + 1] & 0x3F)
            if is_alphabetic_cp(cp):
                n += 1
                if n >= 2:
                    return True
            i += l
    return False


def is_checkable_token(token: String) -> Bool:
    """At least two alphabetic characters."""
    return is_checkable_range(token, 0, token.byte_length())


def has_checkable_word(text: String) -> Bool:
    var toks = split_whitespace(text)
    for i in range(len(toks)):
        if is_checkable_range(text, toks[i].a, toks[i].b):
            return True
    return False


def hash_str(s: String) -> UInt64:
    """`FxHasher` digest of a `str` (`write(bytes)` then the `0xff` terminator)."""
    var h = FxHasher()
    h.write(s.as_bytes())
    h.write_u8(0xFF)
    return h.finish()


def hash_range(s: String, a: Int, b: Int) -> UInt64:
    """`hash_str(s[a..b])` without building the substring."""
    var h = FxHasher()
    h.write(s.as_bytes()[a:b])
    h.write_u8(0xFF)
    return h.finish()


def hash_u64s(a: UInt64, b: UInt64, c: UInt64, d: UInt64) -> UInt64:
    var h = FxHasher()
    h.write_u64(a)
    h.write_u64(b)
    h.write_u64(c)
    h.write_u64(d)
    return h.finish()


def contains_str(list: List[String], s: String) -> Bool:
    for i in range(len(list)):
        if list[i] == s:
            return True
    return False


def trim_str(s: String) -> String:
    """Rust `str::trim` (Unicode whitespace both ends)."""
    var toks = split_whitespace(s)
    if len(toks) == 0:
        return String()
    var v = SV.of(s)
    var a = toks[0].a
    var b = toks[len(toks) - 1].b
    _ = s.byte_length()
    _ = v.n
    return slice_str(s, a, b)
