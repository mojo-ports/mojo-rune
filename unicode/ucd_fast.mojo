# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/word.rs and normalize.rs (ASCII fast paths)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ASCII fast paths of `word.rs` (SWAR masks, `WordBoundIndices::next` ASCII shortcuts) and
`normalize.rs` (`ascii_prefix_len`, trivial-NFC shortcut). They are separate from `word.mojo` and
`normalize.mojo` (single-writer rule for step 5 files); each falls back to the general path, so
the output equals the slow path."""
from std.bit import count_trailing_zeros
from enums import WordBreak
from word import WordScan, next_word, WordSegment
from normalize import Normalized, to_nfc, to_nfd, normalize_nfc, decompose_nfd

comptime SWAR_LO: UInt64 = 0x0101_0101_0101_0101
comptime SWAR_HI: UInt64 = 0x8080_8080_8080_8080
comptime SWAR_LO7: UInt64 = 0x7F7F_7F7F_7F7F_7F7F


def splat(b: UInt8) -> UInt64:
    return UInt64(b) * SWAR_LO


def in_range_lo7(lo7: UInt64, lo: UInt8, hi: UInt8) -> UInt64:
    """Bit 7 of each lane set iff its low 7 bits lie in `lo..=hi` (`lo7` already masked)."""
    return (~(lo7 + splat(127 - hi))) & (lo7 + splat(128 - lo)) & SWAR_HI


def eq_byte(w: UInt64, b: UInt8) -> UInt64:
    var x = w ^ splat(b)
    return (~(((x & SWAR_LO7) + SWAR_LO7) | x)) & SWAR_HI


def not_ident_mask(w: UInt64) -> UInt64:
    """Bit 7 of each lane set iff that byte is not in `[A-Za-z0-9_]`."""
    var lo = w & SWAR_LO7
    var ident = (
        in_range_lo7(lo, 65, 90)
        | in_range_lo7(lo, 97, 122)
        | in_range_lo7(lo, 48, 57)
        | eq_byte(w, 95)
    )
    return ((w & SWAR_HI) | ~ident) & SWAR_HI


def not_space_mask(w: UInt64) -> UInt64:
    """Bit 7 of each lane set iff that byte is not ASCII space."""
    var x = w ^ splat(32)
    return (((x & SWAR_LO7) + SWAR_LO7) | x) & SWAR_HI


def is_ascii_ident(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or (b >= 48 and b <= 57) or b == 95


def expected_ascii_wb(b: UInt8) -> WordBreak:
    if (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
        return WordBreak.ALetter
    if b >= 48 and b <= 57:
        return WordBreak.Numeric
    if b == 95:
        return WordBreak.ExtendNumLet
    if b == 32:
        return WordBreak.WSegSpace
    if b == 13:
        return WordBreak.CR
    if b == 10:
        return WordBreak.LF
    if b == 0x0B or b == 0x0C:
        return WordBreak.Newline
    if b == 58:
        return WordBreak.MidLetter
    if b == 44 or b == 59:
        return WordBreak.MidNum
    if b == 46:
        return WordBreak.MidNumLet
    if b == 39:
        return WordBreak.SingleQuote
    if b == 34:
        return WordBreak.DoubleQuote
    return WordBreak.Other


def load_le64[o: ImmOrigin](b: Span[UInt8, o], at: Int) -> UInt64:
    var w: UInt64 = 0
    for i in range(8):
        w |= UInt64(b[at + i]) << UInt64(8 * i)
    return w


def scan_ascii_until[o: ImmOrigin](b: Span[UInt8, o], start: Int, stop_ident: Bool) -> Int:
    """Length of the run at `start` of ident bytes (`stop_ident`) or spaces; 8 bytes at a time."""
    var n = len(b)
    var i = start
    while i + 8 <= n:
        var w = load_le64(b, i)
        var m = not_ident_mask(w) if stop_ident else not_space_mask(w)
        if m != 0:
            return i - start + Int(count_trailing_zeros(m) >> 3)
        i += 8
    while i < n:
        var x = b[i]
        var stop = (not is_ascii_ident(x)) if stop_ident else (x != 32)
        if stop:
            return i - start
        i += 1
    return n - start


def ascii_prefix_len[o: ImmOrigin](b: Span[UInt8, o], start: Int = 0) -> Int:
    """Length of the longest ASCII (`< 0x80`) prefix of `b[start:]`."""
    var n = len(b)
    var i = start
    while i + 8 <= n:
        if (load_le64(b, i) & SWAR_HI) != 0:
            break
        i += 8
    while i < n and b[i] < 0x80:
        i += 1
    return i - start


def next_word_fast[o: ImmOrigin](b: Span[UInt8, o], mut scan: WordScan) -> Optional[Int]:
    """`next_word` with the Rust ASCII shortcuts; falls back to the general path otherwise."""
    var n = len(b)
    var base = scan.pos
    if base >= n:
        return Optional[Int]()
    var b0 = b[base]
    if b0 < 0x80:
        var rest = b[base:]
        if is_ascii_ident(b0):
            var k = scan_ascii_until(rest, 0, True)
            if k >= len(rest):
                scan.cached = Optional[WordBreak]()
                scan.pos = base + k
                return Optional[Int](scan.pos)
            var next_b = rest[k]
            var prev_b = rest[k - 1]
            var is_bridge = False
            if (prev_b >= 65 and prev_b <= 90) or (prev_b >= 97 and prev_b <= 122):
                is_bridge = next_b == 58 or next_b == 46 or next_b == 39
            elif prev_b >= 48 and prev_b <= 57:
                is_bridge = next_b == 44 or next_b == 59 or next_b == 46 or next_b == 39
            if next_b < 0x80 and not is_bridge:
                scan.cached = Optional[WordBreak]()
                scan.pos = base + k
                return Optional[Int](scan.pos)
        elif b0 == 32:
            var k = scan_ascii_until(rest, 0, False)
            if k >= len(rest) or rest[k] < 0x80:
                scan.cached = Optional[WordBreak]()
                scan.pos = base + k
                return Optional[Int](scan.pos)
        elif b0 == 13:
            var ln = 2 if (len(rest) > 1 and rest[1] == 10) else 1
            scan.cached = Optional[WordBreak]()
            scan.pos = base + ln
            return Optional[Int](scan.pos)
        elif b0 == 10 or b0 == 0x0B or b0 == 0x0C or len(rest) < 2 or rest[1] < 0x80:
            scan.cached = Optional[WordBreak]()
            scan.pos = base + 1
            return Optional[Int](scan.pos)
    return next_word(b, scan)


def split_word_bound_indices_fast(text: String) -> List[WordSegment]:
    var out = List[WordSegment]()
    var b = text.as_bytes()
    var scan = WordScan()
    while True:
        var start = scan.pos
        var e = next_word_fast(b, scan)
        if not e:
            break
        out.append(WordSegment(start, String(unsafe_from_utf8=b[start : e.value()])))
    return out^


def word_break_boundaries_fast(text: String) -> List[Int]:
    var out = List[Int]()
    out.append(0)
    var b = text.as_bytes()
    var scan = WordScan()
    while True:
        var e = next_word_fast(b, scan)
        if not e:
            break
        out.append(e.value())
    return out^


def is_trivial_nfc[o: ImmOrigin](b: Span[UInt8, o], ascii_end: Int) -> Bool:
    """All-ASCII, or every byte after the ASCII prefix is below 0xCC (no combining mark lead)."""
    if ascii_end == len(b):
        return True
    for i in range(ascii_end, len(b)):
        if b[i] >= 0xCC:
            return False
    return True


def to_nfc_fast(input: String) -> Normalized:
    var b = input.as_bytes()
    if is_trivial_nfc(b, ascii_prefix_len(b)):
        return Normalized(True, input)
    return to_nfc(input)


def normalize_nfc_fast(input: String, mut out: String):
    var b = input.as_bytes()
    if is_trivial_nfc(b, ascii_prefix_len(b)):
        out = input
        return
    normalize_nfc(input, out)


def decompose_nfd_fast(input: String, mut out: String):
    var b = input.as_bytes()
    if ascii_prefix_len(b) == len(b):
        out = input
        return
    decompose_nfd(input, out)


def to_nfd_fast(input: String) -> Normalized:
    var b = input.as_bytes()
    if ascii_prefix_len(b) == len(b):
        return Normalized(True, input)
    return to_nfd(input)
