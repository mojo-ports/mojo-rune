# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/dic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact flat-arena Hunspell `.dic` parser and sorted stem store.

All base stems live in one contiguous byte arena ordered by stem bytes, indexed by `StemEntry`
records and a shared deduplicated `FlagSetPool`. Runtime additions via `Dictionary.add` append to a
small side arena so the base allocation stays immutable. Rust's visitor closures
(`for_each_flags`, `for_each_onlyupcase_stem`, `for_each_entry`) become index ranges the caller loops over.
"""

from std.collections import Dict

from rune_hunspell.hunspell_case import CaseKind, classify_case, push_upper_key, to_upper_key
from rune_hunspell.hunspell_error import (
    MAX_ARENA_BYTES,
    MAX_DIC_WORDS,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.hunspell_flags import (
    EMPTY_FLAG_SET,
    Flag,
    FlagMode,
    FlagSetPool,
    decode_flags_or_alias,
)
from rune_hunspell.hunspell_util import Buf, Lines, SV, Words, is_ascii_lower, parse_unsigned, utf8_len


struct StemEntry(Copyable, ImplicitlyCopyable):
    """Stem descriptor referencing a contiguous UTF-8 arena and the `FlagSetPool`."""

    var offset: Int
    var len: Int
    var flag_idx: Int

    @always_inline
    def __init__(out self, offset: Int, len: Int, flag_idx: Int):
        self.offset = offset
        self.len = len
        self.flag_idx = flag_idx


struct OnlyUpcaseEntry(Copyable, ImplicitlyCopyable):
    """Mapping from a canonical uppercase-folded lookup key to its original stem slice."""

    var offset: Int
    var len: Int
    var stem_len: Int
    var stem_offset: Int

    def __init__(out self, offset: Int, len: Int, stem_len: Int, stem_offset: Int):
        self.offset = offset
        self.len = len
        self.stem_len = stem_len
        self.stem_offset = stem_offset


@always_inline
def _slice_of(arena: SV, offset: Int, len: Int) -> SV:
    return arena.sub(offset, offset + len)


@always_inline
def stem_of(arena: SV, e: StemEntry) -> SV:
    return arena.sub(e.offset, e.offset + e.len)


def append_stem(mut arena: Buf, stem: SV) raises HunspellError -> Tuple[Int, Int]:
    if stem.n > 65535:
        raise HunspellError(HunspellErrorKind.WordTooLong)
    if arena.len() + stem.n > MAX_ARENA_BYTES:
        raise HunspellError(HunspellErrorKind.LimitExceeded)
    var off = arena.len()
    arena.push_sv(stem)
    return (off, stem.n)


def starts_morph_tag(s: SV) -> Bool:
    """True if `s` starts with a two-letter lowercase Hunspell morph tag (`po:`, `st:`, ...)."""
    var t = s.trim_ascii_start()
    return t.n >= 3 and is_ascii_lower(t.at(0)) and is_ascii_lower(t.at(1)) and t.at(2) == 58


def parse_dic_line(
    line: SV,
    flag_mode: FlagMode,
    flag_aliases: List[Int],
    ignore_chars: List[UInt32],
    line_no: Int,
    mut stem_buf: Buf,
    mut flag_buf: List[Flag],
) raises HunspellError -> Optional[Int]:
    """Parses `stem[/flags][ morph...]` into `stem_buf` and `flag_buf`.

    Honors `\\/` -> `/` and `\\\\` -> `\\` escapes inside the stem and strips trailing `\\t...` or
    space-delimited morphological tags (e.g. ` po:noun`).
    """
    stem_buf.clear()
    flag_buf.clear()
    var head = line
    for i in range(line.n):
        if line.at(i) == 9:
            head = line.upto(i)
            break
    var slash_pos = -1
    var clean_end = head.n
    var has_escape = False
    for idx in range(head.n):
        var b = head.at(idx)
        if b == 92:
            has_escape = True
            break
        elif b == 47:
            slash_pos = idx
            clean_end = idx
            break
        elif b == 32 and starts_morph_tag(head.from_(idx + 1)):
            clean_end = idx
            break

    if not has_escape:
        var h = head.upto(clean_end)
        var e = h.n
        while e > 0 and h.at(e - 1) == 32:
            e -= 1
        stem_buf.push_sv(h.upto(e))
    else:
        var escaped = False
        var idx = 0
        while idx < head.n:
            var cl = utf8_len(head.at(idx))
            var ch = head.cp_at(idx)
            if escaped:
                if ch == 47 or ch == 92:
                    stem_buf.push_cp(ch)
                else:
                    stem_buf.push_byte(92)
                    stem_buf.push_cp(ch)
                escaped = False
                idx += cl
                continue
            if ch == 92:
                escaped = True
                idx += cl
                continue
            if ch == 47:
                slash_pos = idx
                break
            if ch == 32 and starts_morph_tag(head.from_(idx + 1)):
                break
            stem_buf.push_cp(ch)
            idx += cl
        if escaped:
            stem_buf.push_byte(92)
        while stem_buf.len() > 0 and stem_buf.view().at(stem_buf.len() - 1) == 32:
            stem_buf.pop_byte()
    if len(ignore_chars) > 0:
        # In-place retain: the write cursor never passes the read cursor.
        var sv = stem_buf.view()
        var wp = 0
        var i = 0
        while i < sv.n:
            var cl = utf8_len(sv.at(i))
            var ch = sv.cp_at(i)
            var drop = False
            for k in range(len(ignore_chars)):
                if ignore_chars[k] == ch:
                    drop = True
                    break
            if not drop:
                if wp != i:
                    for j in range(cl):
                        sv.p.unsafe_store(wp + j, sv.p.unsafe_load(i + j))
                wp += cl
            i += cl
        stem_buf.truncate(wp)
    if stem_buf.len() == 0:
        return None
    if slash_pos >= 0:
        var after = head.from_(slash_pos + 1)
        var flag_tok = after
        for i in range(after.n):
            if after.at(i) == 32:
                flag_tok = after.upto(i)
                break
        return decode_flags_or_alias(flag_mode, flag_aliases, flag_tok, line_no, flag_buf)
    return None


def _entry_less(arena: SV, a: StemEntry, b: StemEntry) -> Bool:
    var c = stem_of(arena, a).cmp(stem_of(arena, b))
    if c != 0:
        return c < 0
    return a.flag_idx < b.flag_idx


def _merge_sort_entries(mut v: List[StemEntry], arena: SV):
    """Stable merge sort by `(stem, flag_idx)` (Rust's `sort_unstable_by` result is order-independent here)."""
    var n = len(v)
    if n < 2:
        return
    var src = v.copy()
    var dst = v.copy()
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var l = i
            var r = mid
            var k = i
            while l < mid and r < hi:
                if _entry_less(arena, src[r], src[l]):
                    dst[k] = src[r]
                    r += 1
                else:
                    dst[k] = src[l]
                    l += 1
                k += 1
            while l < mid:
                dst[k] = src[l]
                l += 1
                k += 1
            while r < hi:
                dst[k] = src[r]
                r += 1
                k += 1
            i += 2 * width
        var t = src^
        src = dst^
        dst = t^
        width *= 2
    v = src^


struct WordList(Movable):
    """Sorted flat-arena dictionary word store with a separate compact arena for runtime `add`."""

    var arena: Buf
    var entries: List[StemEntry]
    var first_byte_starts: List[Int]
    var onlyupcase_arena: Buf
    var onlyupcase: List[OnlyUpcaseEntry]
    var added_arena: Buf
    var added_entries: List[StemEntry]
    var added_onlyupcase_arena: Buf
    var added_onlyupcase: List[OnlyUpcaseEntry]
    var has_flagged_allcap: Bool
    var flags: FlagSetPool

    def __init__(out self):
        self.arena = Buf()
        self.entries = List[StemEntry]()
        self.first_byte_starts = List[Int]()
        self.onlyupcase_arena = Buf()
        self.onlyupcase = List[OnlyUpcaseEntry]()
        self.added_arena = Buf()
        self.added_entries = List[StemEntry]()
        self.added_onlyupcase_arena = Buf()
        self.added_onlyupcase = List[OnlyUpcaseEntry]()
        self.has_flagged_allcap = False
        self.flags = FlagSetPool()

    @staticmethod
    def parse(
        dic_in: SV,
        flag_mode: FlagMode,
        flag_aliases: List[Int],
        ignore_chars: List[UInt32],
        var flags: FlagSetPool,
        mut flag_index: Dict[String, Int],
    ) raises HunspellError -> WordList:
        """Parses a UTF-8 Hunspell `.dic` document into a sorted, compacted flat-arena store."""
        var dic = dic_in
        if dic.n >= 3 and dic.at(0) == 0xEF and dic.at(1) == 0xBB and dic.at(2) == 0xBF:
            dic = dic.from_(3)
        var lines = Lines(dic)
        var first_o = lines.next()
        if not first_o:
            raise HunspellError(HunspellErrorKind.MissingWordCount)
        var first_words = Words(first_o.value().trim_ascii())
        var first_tok = first_words.next()
        if not first_tok:
            raise HunspellError(HunspellErrorKind.InvalidWordCount)
        var declared = parse_unsigned(first_tok.value(), 18446744073709551615)
        if not declared:
            raise HunspellError(HunspellErrorKind.InvalidWordCount)

        var raw_arena = Buf()
        var entries = List[StemEntry]()
        var stem_buf = Buf()
        var flag_buf = List[Flag]()
        var already_sorted = True
        var has_dup = False
        var line_no = 1
        while True:
            var raw_o = lines.next()
            if not raw_o:
                break
            line_no += 1
            var raw_line = raw_o.value()
            var trimmed_end = raw_line.trim_end_set(13, 32, 9)
            if trimmed_end.n == 0:
                continue
            var j = 0
            while j < trimmed_end.n and (trimmed_end.at(j) == 32 or trimmed_end.at(j) == 9):
                j += 1
            if j < trimmed_end.n and trimmed_end.at(j) == 35:
                continue
            var alias_idx = parse_dic_line(
                trimmed_end, flag_mode, flag_aliases, ignore_chars, line_no, stem_buf, flag_buf
            )
            if stem_buf.len() == 0:
                continue
            if len(entries) >= MAX_DIC_WORDS:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            var flag_idx: Int
            if alias_idx:
                flag_idx = alias_idx.value()
            elif len(flag_buf) == 0:
                flag_idx = EMPTY_FLAG_SET
            else:
                flag_idx = flags.intern_indexed(flag_buf, flag_index)
            var st = append_stem(raw_arena, stem_buf.view())
            if len(entries) > 0:
                var prev = entries[len(entries) - 1]
                var prev_stem = stem_of(raw_arena.view(), prev)
                var c = prev_stem.cmp(stem_buf.view())
                if c == 0:
                    if prev.flag_idx > flag_idx:
                        c = 1
                    elif prev.flag_idx < flag_idx:
                        c = -1
                if c > 0:
                    already_sorted = False
                elif c == 0:
                    has_dup = True
            entries.append(StemEntry(st[0], st[1], flag_idx))

        var w = WordList()
        if already_sorted and not has_dup:
            w.arena = raw_arena^
        else:
            var rv = raw_arena.view()
            _merge_sort_entries(entries, rv)
            # dedup_by: drop an entry equal (flags and stem) to its predecessor.
            var wi = 0
            for r in range(len(entries)):
                if wi > 0:
                    var p = entries[wi - 1]
                    var q = entries[r]
                    if p.flag_idx == q.flag_idx and stem_of(rv, p).eq(stem_of(rv, q)):
                        continue
                entries[wi] = entries[r]
                wi += 1
            entries.shrink(wi)
            w.arena = _compact_sorted_arena(rv, entries)
            raw_arena.keep()
        w.first_byte_starts = _build_first_byte_starts(w.arena.view(), entries)
        _build_onlyupcase(w, entries)
        w.entries = entries^
        w.flags = flags^
        return w^

    @always_inline
    def len(self) -> Int:
        return len(self.entries) + len(self.added_entries)

    def base_bucket(self, word: SV) -> Tuple[Int, Int]:
        """Range of base `entries` sharing `word`'s leading UTF-8 byte (`0..first_byte_starts[0]` when empty)."""
        if word.n > 0:
            var b = Int(word.at(0))
            return (self.first_byte_starts[b], self.first_byte_starts[b + 1])
        return (0, self.first_byte_starts[0])

    def find_base(self, word: SV) -> Tuple[Int, Int]:
        """Index range of base entries whose stem equals `word` (empty range when absent)."""
        var bk = self.base_bucket(word)
        var lo = bk[0]
        var hi = bk[1]
        if lo >= hi:
            return (0, 0)
        var av = self.arena.view()
        var a = lo
        var b = hi
        # Every stem in the bucket shares `word`'s first byte: compare from the second.
        var w1 = word.from_(1)
        while a < b:
            var mid = a + (b - a) // 2
            if stem_of(av, self.entries[mid]).from_(1).lt(w1):
                a = mid + 1
            else:
                b = mid
        var e = a
        while e < hi and stem_of(av, self.entries[e]).from_(1).eq(w1):
            e += 1
        return (a, e)

    def find_added(self, word: SV) -> Tuple[Int, Int]:
        var n = len(self.added_entries)
        if n == 0:
            return (0, 0)
        var av = self.added_arena.view()
        var a = 0
        var b = n
        while a < b:
            var mid = a + (b - a) // 2
            if stem_of(av, self.added_entries[mid]).lt(word):
                a = mid + 1
            else:
                b = mid
        var e = a
        while e < n and stem_of(av, self.added_entries[e]).eq(word):
            e += 1
        return (a, e)

    def has_onlyupcase_stems(self) -> Bool:
        return len(self.onlyupcase) > 0 or len(self.added_onlyupcase) > 0

    def has_onlyupcase(self) -> Bool:
        return self.has_flagged_allcap or self.has_onlyupcase_stems()

    def find_onlyupcase(self, key: SV, added: Bool) -> Tuple[Int, Int]:
        """Index range of `onlyupcase` entries (base or runtime-added table) whose uppercase key equals `key`."""
        if added:
            var n = len(self.added_onlyupcase)
            if n == 0:
                return (0, 0)
            var ka = self.added_onlyupcase_arena.view()
            var a = 0
            var b = n
            while a < b:
                var mid = a + (b - a) // 2
                var e = self.added_onlyupcase[mid]
                if _slice_of(ka, e.offset, e.len).lt(key):
                    a = mid + 1
                else:
                    b = mid
            var h = a
            while h < n:
                var e2 = self.added_onlyupcase[h]
                if not _slice_of(ka, e2.offset, e2.len).eq(key):
                    break
                h += 1
            return (a, h)
        var n2 = len(self.onlyupcase)
        if n2 == 0:
            return (0, 0)
        var kb = self.onlyupcase_arena.view()
        var a2 = 0
        var b2 = n2
        while a2 < b2:
            var mid = a2 + (b2 - a2) // 2
            var e = self.onlyupcase[mid]
            if _slice_of(kb, e.offset, e.len).lt(key):
                a2 = mid + 1
            else:
                b2 = mid
        var h2 = a2
        while h2 < n2:
            var e3 = self.onlyupcase[h2]
            if not _slice_of(kb, e3.offset, e3.len).eq(key):
                break
            h2 += 1
        return (a2, h2)

    @always_inline
    def onlyupcase_stem(self, i: Int, added: Bool) -> SV:
        if added:
            var e = self.added_onlyupcase[i]
            return _slice_of(self.added_arena.view(), e.stem_offset, e.stem_len)
        var e2 = self.onlyupcase[i]
        return _slice_of(self.arena.view(), e2.stem_offset, e2.stem_len)

    def add_line(
        mut self,
        line: SV,
        flag_mode: FlagMode,
        flag_aliases: List[Int],
        ignore_chars: List[UInt32],
    ) raises HunspellError:
        """Parses a single `.dic` line and inserts it into the runtime side arena."""
        if line.contains_byte(10) or line.contains_byte(13):
            raise HunspellError(HunspellErrorKind.InvalidWord)
        var e = line.n
        while e > 0 and (line.at(e - 1) == 32 or line.at(e - 1) == 9):
            e -= 1
        var trimmed = line.upto(e)
        if trimmed.trim_ascii_start().n == 0:
            raise HunspellError(HunspellErrorKind.EmptyWord)
        var stem_buf = Buf()
        var flag_buf = List[Flag]()
        var alias_idx = parse_dic_line(trimmed, flag_mode, flag_aliases, ignore_chars, 1, stem_buf, flag_buf)
        if stem_buf.len() == 0:
            raise HunspellError(HunspellErrorKind.EmptyWord)
        if len(self.added_entries) >= MAX_DIC_WORDS:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        var flag_idx: Int
        if alias_idx:
            flag_idx = alias_idx.value()
        elif len(flag_buf) == 0:
            flag_idx = EMPTY_FLAG_SET
        else:
            flag_idx = self.flags.intern_linear(flag_buf)
        var word = stem_buf.view()
        var pos = 0
        var hi = len(self.added_entries)
        while pos < hi:
            var mid = pos + (hi - pos) // 2
            var en = self.added_entries[mid]
            var s = stem_of(self.added_arena.view(), en)
            var less = s.lt(word) or (s.eq(word) and en.flag_idx < flag_idx)
            if less:
                pos = mid + 1
            else:
                hi = mid
        if pos < len(self.added_entries):
            var existing = self.added_entries[pos]
            if stem_of(self.added_arena.view(), existing).eq(word) and existing.flag_idx == flag_idx:
                return
        # Reuse an adjacent identical stem slice in `added_arena` when inserting a homonym.
        var offset: Int
        var length: Int
        var reuse = False
        var same = StemEntry(0, 0, 0)
        if pos < len(self.added_entries) and stem_of(self.added_arena.view(), self.added_entries[pos]).eq(word):
            same = self.added_entries[pos]
            reuse = True
        elif pos > 0 and stem_of(self.added_arena.view(), self.added_entries[pos - 1]).eq(word):
            same = self.added_entries[pos - 1]
            reuse = True
        if reuse:
            offset = same.offset
            length = same.len
        else:
            var r = append_stem(self.added_arena, word)
            offset = r[0]
            length = r[1]
        var case_kind = classify_case(word)
        var flagged_allcap = case_kind == CaseKind.AllCap and flag_idx != EMPTY_FLAG_SET
        if case_kind == CaseKind.Mixed or flagged_allcap:
            var key = to_upper_key(word)
            if not key.view().eq(word) and key.len() <= 65535:
                self.insert_added_onlyupcase(key.view(), word, offset, length)
            key.keep()
        if flagged_allcap:
            self.has_flagged_allcap = True
        self.added_entries.insert(pos, StemEntry(offset, length, flag_idx))
        stem_buf.keep()

    def insert_added_onlyupcase(mut self, upper_key: SV, stem: SV, stem_offset: Int, stem_len: Int) raises HunspellError:
        var pos = 0
        var hi = len(self.added_onlyupcase)
        while pos < hi:
            var mid = pos + (hi - pos) // 2
            var en = self.added_onlyupcase[mid]
            var k = _slice_of(self.added_onlyupcase_arena.view(), en.offset, en.len)
            var less = k.lt(upper_key)
            if not less and k.eq(upper_key):
                less = _slice_of(self.added_arena.view(), en.stem_offset, en.stem_len).lt(stem)
            if less:
                pos = mid + 1
            else:
                hi = mid
        if pos < len(self.added_onlyupcase):
            var ex = self.added_onlyupcase[pos]
            if _slice_of(self.added_onlyupcase_arena.view(), ex.offset, ex.len).eq(upper_key) and _slice_of(
                self.added_arena.view(), ex.stem_offset, ex.stem_len
            ).eq(stem):
                return
        var offset: Int
        var length: Int
        var reuse = False
        var same = OnlyUpcaseEntry(0, 0, 0, 0)
        if pos < len(self.added_onlyupcase) and _slice_of(
            self.added_onlyupcase_arena.view(), self.added_onlyupcase[pos].offset, self.added_onlyupcase[pos].len
        ).eq(upper_key):
            same = self.added_onlyupcase[pos]
            reuse = True
        elif pos > 0 and _slice_of(
            self.added_onlyupcase_arena.view(),
            self.added_onlyupcase[pos - 1].offset,
            self.added_onlyupcase[pos - 1].len,
        ).eq(upper_key):
            same = self.added_onlyupcase[pos - 1]
            reuse = True
        if reuse:
            offset = same.offset
            length = same.len
        else:
            var r = append_stem(self.added_onlyupcase_arena, upper_key)
            offset = r[0]
            length = r[1]
        self.added_onlyupcase.insert(pos, OnlyUpcaseEntry(offset, length, stem_len, stem_offset))


def _build_first_byte_starts(arena: SV, entries: List[StemEntry]) raises HunspellError -> List[Int]:
    """257-entry prefix table partitioning sorted `entries` by their first UTF-8 byte."""
    var total = len(entries)
    var starts = List[Int](length=257, fill=total)
    var next_byte = 0
    for idx in range(len(entries)):
        var e = entries[idx]
        if e.len == 0:
            continue
        var b = Int(arena.at(e.offset))
        if next_byte <= b:
            for k in range(next_byte, b + 1):
                starts[k] = idx
            next_byte = b + 1
    return starts^


def _build_onlyupcase(mut w: WordList, entries: List[StemEntry]) raises HunspellError:
    """Builds the sorted canonical-uppercase-key -> original-stem index for mixed-case and flagged
    fold-expanding all-caps stems."""
    var arena = w.arena.view()
    var key_arena = Buf()
    var out = List[OnlyUpcaseEntry]()
    var key_buf = Buf()
    var has_flagged_allcap = False
    var i = 0
    while i < len(entries):
        var first = entries[i]
        var stem = stem_of(arena, first)
        var has_flags = first.flag_idx != EMPTY_FLAG_SET
        var j = i + 1
        while j < len(entries) and stem_of(arena, entries[j]).eq(stem):
            has_flags = has_flags or entries[j].flag_idx != EMPTY_FLAG_SET
            j += 1
        i = j
        var kind = classify_case(stem)
        if kind == CaseKind.Mixed:
            pass
        elif kind == CaseKind.AllCap:
            if not has_flags:
                continue
            has_flagged_allcap = True
        else:
            continue
        key_buf.clear()
        push_upper_key(stem, key_buf)
        if key_buf.view().eq(stem) or key_buf.len() > 65535:
            continue
        var st = append_stem(key_arena, key_buf.view())
        out.append(OnlyUpcaseEntry(st[0], st[1], first.len, first.offset))
    # Insertion-style stable sort by (key, stem); the keys are unique pairs so any order-correct sort matches.
    var kv = key_arena.view()
    for a in range(1, len(out)):
        var x = out[a]
        var b = a
        while b > 0:
            var p = out[b - 1]
            var c = _slice_of(kv, p.offset, p.len).cmp(_slice_of(kv, x.offset, x.len))
            if c == 0:
                c = _slice_of(arena, p.stem_offset, p.stem_len).cmp(_slice_of(arena, x.stem_offset, x.stem_len))
            if c > 0:
                out[b] = p
                b -= 1
            else:
                break
        out[b] = x
    w.onlyupcase_arena = key_arena^
    w.onlyupcase = out^
    w.has_flagged_allcap = has_flagged_allcap


def _compact_sorted_arena(raw_arena: SV, mut entries: List[StemEntry]) -> Buf:
    """Rewrites stems into a single sorted arena and shares `(offset, len)` across adjacent homonyms."""
    var sorted = Buf()
    var has_prev = False
    var po = 0
    var pl = 0
    for k in range(len(entries)):
        var s = stem_of(raw_arena, entries[k])
        if has_prev:
            if sorted.view().sub(po, po + pl).eq(s):
                entries[k].offset = po
                entries[k].len = pl
                continue
        var offset = sorted.len()
        var length = entries[k].len
        sorted.push_sv(s)
        entries[k].offset = offset
        po = offset
        pl = length
        has_prev = True
    return sorted^
