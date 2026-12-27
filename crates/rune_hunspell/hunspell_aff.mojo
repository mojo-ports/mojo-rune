# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/aff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hunspell `.aff` data model and indexed affix, conversion, replacement, and break tables."""

from rune_hunspell.hunspell_condition import AffixRule, Condition, ConditionPool, set_ascii
from rune_hunspell.hunspell_error import (
    MAX_ARENA_BYTES,
    MAX_WORD_BYTES,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.hunspell_flags import Flag, FlagMode, FlagSetPool
from rune_hunspell.hunspell_util import Buf, SV, sort_unstable_by_key32, utf8_len

comptime DEFAULT_COMPOUND_MIN = 3
"""Default minimum compound-part length in Unicode scalar values (per Hunspell spec)."""
comptime DEFAULT_MAX_NGRAM_SUGS = 4
comptime DEFAULT_MAX_DIFF = 5


enum PosKind(Copyable, ImplicitlyCopyable, Equatable):
    case Standalone
    case Begin
    case Middle
    case End
    case Any
    case Rule


struct CompoundPos(Copyable, ImplicitlyCopyable, Equatable):
    """Position of a word piece during compound validation (Rust enum; `flag` is the `Rule(Flag)` payload)."""

    var kind: PosKind
    var flag: Flag

    @always_inline
    def __init__(out self, kind: PosKind, flag: Flag = 0):
        self.kind = kind
        self.flag = flag

    @always_inline
    def __eq__(self, o: Self) -> Bool:
        return self.kind == o.kind and self.flag == o.flag


enum CompoundQuant(Copyable, ImplicitlyCopyable, Equatable):
    case One
    case ZeroOrOne
    case ZeroOrMore


struct CompoundAtom(Copyable, ImplicitlyCopyable):
    var flag: Flag
    var quant: CompoundQuant

    def __init__(out self, flag: Flag, quant: CompoundQuant):
        self.flag = flag
        self.quant = quant


struct CompoundRuleTable(Copyable, Movable):
    """Flat storage for compiled `COMPOUNDRULE` patterns."""

    var atoms: List[CompoundAtom]
    var rule_off: List[Int]
    var rule_len: List[Int]

    def __init__(out self):
        self.atoms = List[CompoundAtom]()
        self.rule_off = List[Int]()
        self.rule_len = List[Int]()

    @always_inline
    def is_empty(self) -> Bool:
        return len(self.rule_off) == 0

    @always_inline
    def len(self) -> Int:
        return len(self.rule_off)

    @always_inline
    def atom(self, rule: Int, idx: Int) -> CompoundAtom:
        return self.atoms[self.rule_off[rule] + idx]

    @always_inline
    def rule_atoms(self, rule: Int) -> Int:
        return self.rule_len[rule]


enum BreakAnchor(Copyable, ImplicitlyCopyable, Equatable):
    case Anywhere
    case Start
    case End


struct BreakRule(Copyable, Movable):
    var anchor: BreakAnchor
    var pattern: Buf

    def __init__(out self, anchor: BreakAnchor, pattern: Buf):
        self.anchor = anchor
        self.pattern = pattern.copy()


struct ConvRule(Copyable, Movable):
    """Single `ICONV` or `OCONV` pair; a trailing `_` in the pattern is stripped and sets `anchor_end`."""

    var from_: Buf
    var to: Buf
    var anchor_end: Bool

    def __init__(out self, from_: Buf, to: Buf, anchor_end: Bool):
        self.from_ = from_.copy()
        self.to = to.copy()
        self.anchor_end = anchor_end


@always_inline
def byte_mask_64(s: SV) -> UInt64:
    """Maps each byte `b` to bit `b & 63`."""
    var mask: UInt64 = 0
    for i in range(s.n):
        mask |= UInt64(1) << UInt64(s.at(i) & 63)
    return mask


@always_inline
def set_byte_bit(mut bits: SIMD[DType.uint64, 4], b: UInt8):
    bits[Int(b >> 6)] = bits[Int(b >> 6)] | (UInt64(1) << UInt64(b & 63))


@always_inline
def has_byte_bit(bits: SIMD[DType.uint64, 4], b: UInt8) -> Bool:
    return (bits[Int(b >> 6)] & (UInt64(1) << UInt64(b & 63))) != 0


struct ConvTable(Copyable, Movable):
    """Longest-match `ICONV` / `OCONV` substitution table with a 256-bit first-byte filter."""

    var rules: List[ConvRule]
    var first_byte: SIMD[DType.uint64, 4]

    def __init__(out self):
        self.rules = List[ConvRule]()
        self.first_byte = SIMD[DType.uint64, 4](0)

    @staticmethod
    def from_rules(var rules: List[ConvRule]) -> ConvTable:
        var t = ConvTable()
        for i in range(len(rules)):
            if rules[i].from_.len() > 0:
                set_byte_bit(t.first_byte, rules[i].from_.view().at(0))
        t.rules = rules^
        return t^

    @always_inline
    def has_first_byte(self, b: UInt8) -> Bool:
        return has_byte_bit(self.first_byte, b)

    def apply(self, input: SV, mut out: Buf) -> Int:
        """Greedy longest-match conversion of `input`.

        Returns 0 when nothing changed (use `input`), 1 when the result was written to `out`, and -1
        when expansion would exceed `MAX_WORD_BYTES` (Rust `None`).
        """
        if len(self.rules) == 0:
            return 0
        var any_first = False
        for i in range(input.n):
            if self.has_first_byte(input.at(i)):
                any_first = True
                break
        if not any_first:
            return 0
        var changed = False
        var i = 0
        while i < input.n:
            var tail = input.from_(i)
            if self.has_first_byte(input.at(i)):
                var best = -1
                for r in range(len(self.rules)):
                    var from_ = self.rules[r].from_.view()
                    var matched: Bool
                    if self.rules[r].anchor_end:
                        matched = tail.eq(from_)
                    else:
                        matched = tail.starts_with(from_)
                    if matched:
                        if best < 0:
                            best = r
                        else:
                            var bl = self.rules[best].from_.len()
                            if from_.n > bl or (
                                from_.n == bl and self.rules[r].anchor_end and not self.rules[best].anchor_end
                            ):
                                best = r
                if best >= 0:
                    if not changed:
                        out.clear()
                        out.push_sv(input.upto(i))
                        changed = True
                    var to = self.rules[best].to.view()
                    if out.len() + to.n > MAX_WORD_BYTES:
                        return -1
                    out.push_sv(to)
                    i += self.rules[best].from_.len()
                    continue
            var cl = utf8_len(input.at(i))
            if changed:
                if out.len() + cl > MAX_WORD_BYTES:
                    return -1
                out.push_sv(input.sub(i, i + cl))
            i += cl
        return 1 if changed else 0


struct RepRule(Copyable, Movable):
    """Single `REP` suggestion replacement rule (`_` already expanded to `' '`)."""

    var from_: Buf
    var to: Buf
    var anchor_start: Bool
    var anchor_end: Bool

    def __init__(out self, from_: Buf, to: Buf, anchor_start: Bool, anchor_end: Bool):
        self.from_ = from_.copy()
        self.to = to.copy()
        self.anchor_start = anchor_start
        self.anchor_end = anchor_end


struct RepTable(Copyable, Movable):
    """`REP` rules paired with a dense 64-bit byte-presence mask per rule."""

    var masks: List[UInt64]
    var rules: List[RepRule]

    def __init__(out self):
        self.masks = List[UInt64]()
        self.rules = List[RepRule]()

    @staticmethod
    def from_rules(var rules: List[RepRule]) -> RepTable:
        var t = RepTable()
        for i in range(len(rules)):
            t.masks.append(byte_mask_64(rules[i].from_.view()))
        t.rules = rules^
        return t^

    @always_inline
    def is_empty(self) -> Bool:
        return len(self.rules) == 0


struct MapTable(Copyable, Movable):
    """`MAP` equivalence groups with global and per-group 256-bit first-byte filters."""

    var first_byte: SIMD[DType.uint64, 4]
    var group_first_byte: List[SIMD[DType.uint64, 4]]
    var groups: List[List[Buf]]

    def __init__(out self):
        self.first_byte = SIMD[DType.uint64, 4](0)
        self.group_first_byte = List[SIMD[DType.uint64, 4]]()
        self.groups = List[List[Buf]]()

    @staticmethod
    def from_groups(var groups: List[List[Buf]]) -> MapTable:
        var t = MapTable()
        for g in range(len(groups)):
            var mask = SIMD[DType.uint64, 4](0)
            for m in range(len(groups[g])):
                if groups[g][m].len() > 0:
                    var b = groups[g][m].view().at(0)
                    set_byte_bit(mask, b)
                    set_byte_bit(t.first_byte, b)
            t.group_first_byte.append(mask)
        t.groups = groups^
        return t^

    @always_inline
    def has_first_byte(self, b: UInt8) -> Bool:
        return has_byte_bit(self.first_byte, b)

    def may_match(self, word: SV) -> Bool:
        if len(self.groups) == 0:
            return False
        for i in range(word.n):
            if self.has_first_byte(word.at(i)):
                return True
        return False


struct KeyTable(Copyable, Movable):
    """Indexed `KEY` keyboard-neighbor table preserving exact per-key neighbor order and multiplicity."""

    var neighbors_: List[UInt32]
    var ascii_s: List[Int]
    var ascii_e: List[Int]
    var na_key: List[UInt32]
    var na_s: List[Int]
    var na_e: List[Int]

    def __init__(out self):
        self.neighbors_ = List[UInt32]()
        self.ascii_s = List[Int]()
        self.ascii_e = List[Int]()
        self.na_key = List[UInt32]()
        self.na_s = List[Int]()
        self.na_e = List[Int]()

    @staticmethod
    def from_layout(layout: SV) raises HunspellError -> KeyTable:
        var t = KeyTable()
        # (cur, neighbor) pairs packed as cur << 32 | neighbor, in row-by-row, left-to-right order.
        var pairs = List[UInt64]()
        var row_start = 0
        var pos = 0
        while True:
            if pos >= layout.n or layout.at(pos) == 124:
                var row = layout.sub(row_start, pos)
                var chars = row.chars()
                for j in range(len(chars)):
                    var cur = chars[j]
                    if j > 0 and chars[j - 1] != cur:
                        pairs.append((UInt64(cur) << 32) | UInt64(chars[j - 1]))
                    if j + 1 < len(chars) and chars[j + 1] != cur:
                        pairs.append((UInt64(cur) << 32) | UInt64(chars[j + 1]))
                if pos >= layout.n:
                    break
                row_start = pos + 1
            pos += 1
        if len(pairs) == 0:
            return t^
        # Stable sort by `cur` (insertion sort keeps equal keys in insertion order).
        for i in range(1, len(pairs)):
            var x = pairs[i]
            var j = i
            while j > 0 and (pairs[j - 1] >> 32) > (x >> 32):
                pairs[j] = pairs[j - 1]
                j -= 1
            pairs[j] = x
        for i in range(len(pairs)):
            t.neighbors_.append(UInt32(pairs[i] & 0xFFFFFFFF))
        var start = 0
        while start < len(pairs):
            var key = UInt32(pairs[start] >> 32)
            var end = start + 1
            while end < len(pairs) and UInt32(pairs[end] >> 32) == key:
                end += 1
            if key < 0x80:
                if len(t.ascii_s) == 0:
                    for _ in range(128):
                        t.ascii_s.append(0)
                        t.ascii_e.append(0)
                t.ascii_s[Int(key)] = start
                t.ascii_e[Int(key)] = end
            else:
                t.na_key.append(key)
                t.na_s.append(start)
                t.na_e.append(end)
            start = end
        return t^

    @always_inline
    def is_empty(self) -> Bool:
        return len(self.neighbors_) == 0

    def span(self, ch: UInt32) -> Tuple[Int, Int]:
        """`(start, end)` into `neighbors_` for `ch` (empty when it has no neighbors)."""
        if ch < 0x80:
            if len(self.ascii_s) == 0:
                return (0, 0)
            return (self.ascii_s[Int(ch)], self.ascii_e[Int(ch)])
        var lo = 0
        var hi = len(self.na_key)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if self.na_key[mid] == ch:
                return (self.na_s[mid], self.na_e[mid])
            if self.na_key[mid] < ch:
                lo = mid + 1
            else:
                hi = mid
        return (0, 0)


@always_inline
def _bucket_of(rule: AffixRule, strings: SV, is_prefix: Bool) -> Int:
    if rule.add_len == 0:
        return 256
    if is_prefix:
        return Int(strings.at(rule.add_off))
    return Int(strings.at(rule.add_off + rule.add_len - 1))


struct AffixTable(Copyable, Movable):
    """Affix rules indexed by the first (`PFX`) or last (`SFX`) UTF-8 byte of `add`; bucket 256 holds
    rules with an empty `add` string."""

    var rules: List[AffixRule]
    var bucket_s: List[Int]
    var bucket_e: List[Int]

    def __init__(out self):
        self.rules = List[AffixRule]()
        self.bucket_s = List[Int]()
        self.bucket_e = List[Int]()

    @staticmethod
    def build(var rules: List[AffixRule], strings: SV, is_prefix: Bool) -> AffixTable:
        var t = AffixTable()
        if len(rules) == 0:
            return t^
        # Rust `sort_unstable_by_key(bucket_of)`: reproduce ipnsort's exact equal-key order.
        var keyed = List[UInt64](capacity=len(rules))
        for i in range(len(rules)):
            keyed.append((UInt64(_bucket_of(rules[i], strings, is_prefix)) << 32) | UInt64(i))
        sort_unstable_by_key32(keyed)
        var sorted = List[AffixRule](capacity=len(rules))
        for i in range(len(keyed)):
            sorted.append(rules[Int(keyed[i] & 0xFFFFFFFF)])
        for _ in range(257):
            t.bucket_s.append(0)
            t.bucket_e.append(0)
        var start = 0
        while start < len(sorted):
            var b = _bucket_of(sorted[start], strings, is_prefix)
            var end = start + 1
            while end < len(sorted) and _bucket_of(sorted[end], strings, is_prefix) == b:
                end += 1
            t.bucket_s[b] = start
            t.bucket_e[b] = end
            start = end
        t.rules = sorted^
        return t^

    @always_inline
    def is_empty(self) -> Bool:
        return len(self.rules) == 0


struct SpecialFlags(Copyable, ImplicitlyCopyable):
    """Optional semantic flag IDs declared by single-flag `.aff` directives (-1 is `None`)."""

    var nosuggest: Int
    var forbidden: Int
    var keepcase: Int
    var needaffix: Int
    var circumfix: Int
    var onlyincompound: Int
    var compound_flag: Int
    var compound_begin: Int
    var compound_middle: Int
    var compound_end: Int

    def __init__(out self):
        self.nosuggest = -1
        self.forbidden = -1
        self.keepcase = -1
        self.needaffix = -1
        self.circumfix = -1
        self.onlyincompound = -1
        self.compound_flag = -1
        self.compound_begin = -1
        self.compound_middle = -1
        self.compound_end = -1


def strip_ignored(word: SV, ignore: List[UInt32], mut out: Buf) -> Bool:
    """Strips any character in `ignore` from `word`. Returns False (and leaves `out` alone) when `word`
    is unchanged, True when the stripped text was written to `out`."""
    if len(ignore) == 0:
        return False
    var any_hit = False
    var i = 0
    while i < word.n:
        var ch = word.cp_at(i)
        if _in(ignore, ch):
            any_hit = True
            break
        i += utf8_len(word.at(i))
    if not any_hit:
        return False
    out.clear()
    i = 0
    while i < word.n:
        var l = utf8_len(word.at(i))
        if not _in(ignore, word.cp_at(i)):
            out.push_sv(word.sub(i, i + l))
        i += l
    return True


@always_inline
def _in(ignore: List[UInt32], ch: UInt32) -> Bool:
    for k in range(len(ignore)):
        if ignore[k] == ch:
            return True
    return False


def parse_ignore_chars(raw: SV) -> List[UInt32]:
    """Collects deduplicated Unicode scalars from an `IGNORE` directive token."""
    var out = List[UInt32]()
    var i = 0
    while i < raw.n:
        var ch = raw.cp_at(i)
        if not _in(out, ch):
            out.append(ch)
        i += utf8_len(raw.at(i))
    return out^


def _clean_span(mut off: Int, mut length: Int, mut strings: Buf, ignore: List[UInt32]) raises HunspellError:
    var raw = strings.view().sub(off, off + length)
    var any_hit = False
    var i = 0
    while i < raw.n:
        if _in(ignore, raw.cp_at(i)):
            any_hit = True
            break
        i += utf8_len(raw.at(i))
    if not any_hit:
        return
    var cleaned = Buf()
    _ = strip_ignored(raw, ignore, cleaned)
    if cleaned.len() == 0:
        off = 0
        length = 0
        return
    if strings.len() + cleaned.len() > MAX_ARENA_BYTES:
        raise HunspellError(HunspellErrorKind.LimitExceeded)
    if cleaned.len() > 65535:
        raise HunspellError(HunspellErrorKind.WordTooLong)
    var new_off = strings.len()
    strings.push_sv(cleaned.view())
    off = new_off
    length = cleaned.len()


def strip_affix_ignores(mut rules: List[AffixRule], mut strings: Buf, ignore: List[UInt32]) raises HunspellError:
    """Strips `ignore` characters from every affix rule's `add` and `strip` strings before bucketing."""
    for r in range(len(rules)):
        var ao = rules[r].add_off
        var al = rules[r].add_len
        _clean_span(ao, al, strings, ignore)
        rules[r].add_off = ao
        rules[r].add_len = al
        var so = rules[r].strip_off
        var sl = rules[r].strip_len
        _clean_span(so, sl, strings, ignore)
        rules[r].strip_off = so
        rules[r].strip_len = sl


def push_default_breaks(mut breaks: List[BreakRule]):
    """Hunspell's default hyphen `BREAK` rules when no `BREAK` directive was declared."""
    var dash = Buf()
    dash.push_byte(45)
    breaks.append(BreakRule(BreakAnchor.Start, dash))
    breaks.append(BreakRule(BreakAnchor.End, dash))
    breaks.append(BreakRule(BreakAnchor.Anywhere, dash))


struct AffixData(Movable):
    """Parsed, immutable Hunspell affix configuration."""

    var flag_mode: FlagMode
    var flag_aliases: List[Int]
    var ignore_chars: List[UInt32]
    var try_chars: Buf
    var key_neighbors: KeyTable
    var wordchars: Buf
    var special: SpecialFlags
    var compound_min: Int
    var compound_rules: CompoundRuleTable
    var max_ngram_sugs: Int
    var max_diff: Int
    var only_max_diff: Bool
    var no_split_sugs: Bool
    var fullstrip: Bool
    var has_pfx_cont: Bool
    var has_sfx_cont: Bool
    var breaks: List[BreakRule]
    var iconv: ConvTable
    var oconv: ConvTable
    var rep: RepTable
    var map_groups: MapTable
    var strings: Buf
    var conditions: ConditionPool
    var prefixes: AffixTable
    var suffixes: AffixTable

    def __init__(out self):
        self.flag_mode = FlagMode.Short
        self.flag_aliases = List[Int]()
        self.ignore_chars = List[UInt32]()
        self.try_chars = Buf()
        self.key_neighbors = KeyTable()
        self.wordchars = Buf()
        self.special = SpecialFlags()
        self.compound_min = DEFAULT_COMPOUND_MIN
        self.compound_rules = CompoundRuleTable()
        self.max_ngram_sugs = DEFAULT_MAX_NGRAM_SUGS
        self.max_diff = DEFAULT_MAX_DIFF
        self.only_max_diff = False
        self.no_split_sugs = False
        self.fullstrip = False
        self.has_pfx_cont = False
        self.has_sfx_cont = False
        self.breaks = List[BreakRule]()
        self.iconv = ConvTable()
        self.oconv = ConvTable()
        self.rep = RepTable()
        self.map_groups = MapTable()
        self.strings = Buf()
        self.conditions = ConditionPool()
        self.prefixes = AffixTable()
        self.suffixes = AffixTable()

    @always_inline
    def table_is_empty(self, is_prefix: Bool) -> Bool:
        if is_prefix:
            return len(self.prefixes.rules) == 0
        return len(self.suffixes.rules) == 0

    @always_inline
    def rule_strip(self, rule: AffixRule) -> SV:
        return self.strings.view().sub(rule.strip_off, rule.strip_off + rule.strip_len)

    @always_inline
    def rule_add(self, rule: AffixRule) -> SV:
        return self.strings.view().sub(rule.add_off, rule.add_off + rule.add_len)

    @always_inline
    def has_compound(self) -> Bool:
        return (
            self.special.compound_flag >= 0
            or self.special.compound_begin >= 0
            or self.special.compound_middle >= 0
            or self.special.compound_end >= 0
        )
