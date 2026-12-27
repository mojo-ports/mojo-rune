# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/flags.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hunspell flag encoding modes, decoding, and compact deduplicated flag-set storage."""

from std.collections import Dict

from rune_hunspell.hunspell_error import (
    MAX_FLAG_ALIASES,
    MAX_FLAG_SETS,
    MAX_FLAGS_PER_SET,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.hunspell_util import SV, is_ascii_digit, parse_unsigned, sv_eq_ic, utf8_len

comptime Flag = UInt32
"""Numeric representation of a single decoded Hunspell flag (Short 0..=0xFF, Long/Num 0..=0xFFFF, Utf8 scalar)."""

comptime EMPTY_FLAG_SET = 0
"""Index of the canonical empty flag set inside `FlagSetPool`."""


enum FlagMode(Copyable, ImplicitlyCopyable, Equatable):
    """Encoding of flag lists specified by the `.aff` `FLAG` directive."""

    case Short
    case Long
    case Num
    case Utf8


def flag_mode_parse(token: SV, line: Int) raises HunspellError -> FlagMode:
    """Parses the argument of a `.aff` `FLAG` directive."""
    if sv_eq_ic(token, "default") or sv_eq_ic(token, "short"):
        return FlagMode.Short
    if sv_eq_ic(token, "long"):
        return FlagMode.Long
    if sv_eq_ic(token, "num"):
        return FlagMode.Num
    if sv_eq_ic(token, "utf-8") or sv_eq_ic(token, "utf8"):
        return FlagMode.Utf8
    raise HunspellError(HunspellErrorKind.InvalidFlagMode, line)


def single_byte_flag(ch: UInt32) -> Int:
    """Maps a scalar decoded from ASCII, ISO-8859-1, or ISO-8859-15 back to its single byte (or -1)."""
    if ch <= 0xFF:
        return Int(ch)
    if ch == 0x20AC:
        return 0xA4
    if ch == 0x0160:
        return 0xA6
    if ch == 0x0161:
        return 0xA8
    if ch == 0x017D:
        return 0xB4
    if ch == 0x017E:
        return 0xB8
    if ch == 0x0152:
        return 0xBC
    if ch == 0x0153:
        return 0xBD
    if ch == 0x0178:
        return 0xBE
    return -1


def is_variation_selector(ch: UInt32) -> Bool:
    """Unicode variation selectors (`U+FE00..=U+FE0F` or `U+E0100..=U+E01EF`)."""
    return (ch >= 0xFE00 and ch <= 0xFE0F) or (ch >= 0xE0100 and ch <= 0xE01EF)


def decode_flags(mode: FlagMode, raw: SV, line: Int, mut out: List[Flag]) raises HunspellError:
    """Decodes a flag string into `out` (clearing it first), without sorting or deduplicating."""
    out.clear()
    if raw.n == 0:
        return
    if mode == FlagMode.Short:
        var i = 0
        while i < raw.n:
            if len(out) >= MAX_FLAGS_PER_SET * 2:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            var byte = single_byte_flag(raw.cp_at(i))
            if byte < 0:
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            out.append(Flag(byte))
            i += utf8_len(raw.at(i))
    elif mode == FlagMode.Long:
        var i = 0
        while i < raw.n:
            var hi = single_byte_flag(raw.cp_at(i))
            if hi < 0:
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            i += utf8_len(raw.at(i))
            if i >= raw.n:
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            var lo = single_byte_flag(raw.cp_at(i))
            if lo < 0:
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            i += utf8_len(raw.at(i))
            if len(out) >= MAX_FLAGS_PER_SET * 2:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            out.append((Flag(hi) << 8) | Flag(lo))
    elif mode == FlagMode.Num:
        var start = 0
        var i = 0
        while True:
            if i >= raw.n or raw.at(i) == 44:
                var part = raw.sub(start, i)
                if part.n == 0:
                    raise HunspellError(HunspellErrorKind.InvalidFlag, line)
                var v = parse_unsigned(part, 65535)
                if not v:
                    raise HunspellError(HunspellErrorKind.InvalidFlag, line)
                if len(out) >= MAX_FLAGS_PER_SET * 2:
                    raise HunspellError(HunspellErrorKind.LimitExceeded)
                out.append(Flag(v.value()))
                if i >= raw.n:
                    break
                start = i + 1
            i += 1
    else:
        var i = 0
        while i < raw.n:
            if len(out) >= MAX_FLAGS_PER_SET * 2:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            out.append(raw.cp_at(i))
            i += utf8_len(raw.at(i))


def decode_flags_or_alias(
    mode: FlagMode, aliases: List[Int], raw: SV, line: Int, mut out: List[Flag]
) raises HunspellError -> Optional[Int]:
    """Resolves a flag-list token: with a non-empty alias table a decimal integer selects `aliases[id - 1]`
    (1-based); otherwise decodes literal flags into `out` and returns `None`."""
    out.clear()
    if len(aliases) > 0 and raw.n > 0:
        var all_digits = True
        for i in range(raw.n):
            if not is_ascii_digit(raw.at(i)):
                all_digits = False
                break
        if all_digits:
            var id = parse_unsigned(raw, UInt64(9223372036854775807))
            if not id or id.value() < 1 or id.value() > UInt64(len(aliases)):
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            return aliases[Int(id.value()) - 1]
    decode_flags(mode, raw, line, out)
    return None


struct FlagSetPool(Copyable, Movable):
    """Flat, deduplicated store of sorted Hunspell flag sets (set 0 is the empty set)."""

    var values: List[Flag]
    var offsets: List[UInt32]

    def __init__(out self):
        self.values = List[Flag]()
        self.offsets = List[UInt32]()
        self.offsets.append(0)
        self.offsets.append(0)

    @always_inline
    def start(self, idx: Int) -> Int:
        return Int(self.offsets[idx])

    @always_inline
    def end(self, idx: Int) -> Int:
        return Int(self.offsets[idx + 1])

    @always_inline
    def contains(self, idx: Int, flag: Flag) -> Bool:
        """`contains_flag(pool.get(idx), flag)` for a sorted, deduplicated set."""
        var s = Int(self.offsets[idx])
        var e = Int(self.offsets[idx + 1])
        if e - s <= 8:
            for i in range(s, e):
                if self.values[i] == flag:
                    return True
            return False
        var lo = s
        var hi = e
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var v = self.values[mid]
            if v == flag:
                return True
            if v < flag:
                lo = mid + 1
            else:
                hi = mid
        return False

    @always_inline
    def has_opt(self, idx: Int, target: Int) -> Bool:
        """`has_opt_flag(pool.get(idx), target)` where `target < 0` is `None`."""
        if target < 0:
            return False
        return self.contains(idx, Flag(target))

    def get(self, idx: Int) -> List[Flag]:
        var out = List[Flag]()
        for i in range(self.start(idx), self.end(idx)):
            out.append(self.values[i])
        return out^

    def num_sets(self) -> Int:
        return len(self.offsets) - 1

    def intern_indexed(mut self, mut flags: List[Flag], mut index: Dict[String, Int]) raises HunspellError -> Int:
        """Interns `flags` (sorting and deduplicating in place) using a temporary index map."""
        normalize_flags(flags)
        if len(flags) == 0:
            return EMPTY_FLAG_SET
        var key = String()
        for i in range(len(flags)):
            key += String(flags[i])
            key += ","
        var found = index.get(key)
        if found:
            return found.value()
        var id = self.push_unique(flags)
        index[key] = id
        return id

    def intern_linear(mut self, mut flags: List[Flag]) raises HunspellError -> Int:
        """Interns `flags` by scanning existing sets (cold `Dictionary::add` path)."""
        normalize_flags(flags)
        if len(flags) == 0:
            return EMPTY_FLAG_SET
        var count = len(self.offsets) - 1
        for i in range(1, count):
            var s = self.start(i)
            var e = self.end(i)
            if e - s != len(flags):
                continue
            var same = True
            for k in range(e - s):
                if self.values[s + k] != flags[k]:
                    same = False
                    break
            if same:
                return i
        return self.push_unique(flags)

    def shrink_to_fit(mut self):
        pass

    def push_unique(mut self, flags: List[Flag]) raises HunspellError -> Int:
        var next_idx = len(self.offsets) - 1
        if next_idx > MAX_FLAG_SETS:
            raise HunspellError(HunspellErrorKind.TooManyFlagSets)
        var new_len = len(self.values) + len(flags)
        if new_len > 4294967295:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        for i in range(len(flags)):
            self.values.append(flags[i])
        self.offsets.append(UInt32(new_len))
        return next_idx


def sort_u32(mut v: List[UInt32]):
    """Ascending in-place sort (shell sort; flag lists are short)."""
    var n = len(v)
    var gap = n // 2
    while gap > 0:
        for i in range(gap, n):
            var t = v[i]
            var j = i
            while j >= gap and v[j - gap] > t:
                v[j] = v[j - gap]
                j -= gap
            v[j] = t
        gap //= 2


def normalize_flags(mut flags: List[Flag]) raises HunspellError:
    if len(flags) > 1:
        sort_u32(flags)
        var w = 1
        for r in range(1, len(flags)):
            if flags[r] != flags[w - 1]:
                flags[w] = flags[r]
                w += 1
        flags.shrink(w)
    if len(flags) > MAX_FLAGS_PER_SET:
        raise HunspellError(HunspellErrorKind.LimitExceeded)


def resolve_flag_set(
    mode: FlagMode,
    aliases: List[Int],
    raw: SV,
    line: Int,
    mut scratch: List[Flag],
    mut pool: FlagSetPool,
    mut index: Dict[String, Int],
) raises HunspellError -> Int:
    """Resolves an `AF` alias or literal flag token and interns it into `pool` using `index`."""
    var a = decode_flags_or_alias(mode, aliases, raw, line, scratch)
    if a:
        return a.value()
    return pool.intern_indexed(scratch, index)


def push_flag_alias(
    mut aliases: List[Int],
    mode: FlagMode,
    raw: SV,
    line: Int,
    mut scratch: List[Flag],
    mut pool: FlagSetPool,
    mut index: Dict[String, Int],
) raises HunspellError:
    """Decodes a literal `AF` entry (never referencing prior aliases) and appends its flag-set ID."""
    if len(aliases) >= MAX_FLAG_ALIASES:
        raise HunspellError(HunspellErrorKind.LimitExceeded)
    var empty = List[Int]()
    var id = resolve_flag_set(mode, empty, raw, line, scratch, pool, index)
    aliases.append(id)


def decode_single_flag(mode: FlagMode, raw: SV, line: Int, mut scratch: List[Flag]) raises HunspellError -> Flag:
    """Decodes a token that must represent exactly one Hunspell flag (UTF-8 mode strips trailing
    variation selectors, matching Hunspell v1.7.6)."""
    if mode == FlagMode.Utf8:
        scratch.clear()
        if raw.n == 0:
            raise HunspellError(HunspellErrorKind.InvalidFlag, line)
        var first = raw.cp_at(0)
        if is_variation_selector(first):
            raise HunspellError(HunspellErrorKind.InvalidFlag, line)
        var i = utf8_len(raw.at(0))
        while i < raw.n:
            if not is_variation_selector(raw.cp_at(i)):
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
            i += utf8_len(raw.at(i))
        return first
    return decode_raw_single_flag(mode, raw, line, scratch)


def decode_raw_single_flag(mode: FlagMode, raw: SV, line: Int, mut scratch: List[Flag]) raises HunspellError -> Flag:
    """Decodes a token that must represent exactly one literal flag without stripping variation selectors."""
    decode_flags(mode, raw, line, scratch)
    if len(scratch) != 1:
        raise HunspellError(HunspellErrorKind.InvalidFlag, line)
    return scratch[0]
