# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest/ngram_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Differential and edge-case tests for the first-byte `.dic` index, `parse_dic_line`, upper-bound-pruned
`ngram_3`, ASCII byte scoring, `FlagSet`, and Phase-2B affix precomputation.

Deviations: Rust's `for_each_flags` / `for_each_entry` visitors are index-range loops in Mojo
(`find_base` / `find_added` / entry tables), and `ngram_3_chars_ascii_hay` is folded into the single
`ngram_3_with` scorer (its result is checked through `ngram_3_ascii_above` and `ngram_3_chars_bounded`).
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_hunspell.hunspell_dic import WordList, parse_dic_line, starts_morph_tag
from rune_hunspell.hunspell_error import HunspellError
from rune_hunspell.hunspell_flags import Flag, FlagMode, FlagSetPool, decode_flags_or_alias
from rune_hunspell.hunspell_ngram import MAX_NGRAM_ROOTS, RootEntry, select_ngram_roots
from rune_hunspell.hunspell_ngram_score import (
    AsciiBits,
    FlagSet,
    Floor,
    NeedleNgrams,
    NgramScorer,
    ascii_bits_to_mask64,
    ascii_lower_bits,
    char_bit,
    fold_lowercase,
    lcs_len,
    ngram_3,
    ngram_3_ascii_above,
    ngram_3_chars_bounded,
    ngram_len_upper_bound,
    ngram_penalty,
    ngram_unigram_upper_bound,
)
from rune_hunspell.hunspell_suggest_ctx import MAX_SUGGEST_CHARS
from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.tests.hunspell_test_util import add_err, chk, dadd, dnew, eq_list, has, rep, sug, suggest
from rune_hunspell.hunspell_util import Buf, SV, is_ascii_lower, utf8_len


def cps(s: String) -> List[UInt32]:
    return SV.of(s).chars()


def contains(h: List[UInt32], ch: UInt32) -> Bool:
    for k in range(len(h)):
        if h[k] == ch:
            return True
    return False


def window_eq(a: List[UInt32], ai: Int, b: List[UInt32], bi: Int, n: Int) -> Bool:
    for k in range(n):
        if a[ai + k] != b[bi + k]:
            return False
    return True


def ngram_3_ref(needle: List[UInt32], haystack: List[UInt32], any_mismatch: Bool) -> Int:
    var l1 = len(needle)
    var l2 = len(haystack)
    var max_n = min(min(l1, l2), 3)
    var score = 0
    for n in range(1, max_n + 1):
        var matches = 0
        for i in range(l1 - n + 1):
            var found = False
            for j in range(l2 - n + 1):
                if window_eq(needle, i, haystack, j, n):
                    found = True
                    break
            if found:
                matches += 1
        score += matches
        if matches == 0:
            break
    var excess: Int
    if any_mismatch:
        excess = (l2 - l1 if l2 >= l1 else l1 - l2) - 2
    else:
        excess = l2 - l1 - 2
    if excess > 0:
        score -= excess
    return score


def lcs_ref(a: List[UInt32], b: List[UInt32]) -> Int:
    var prev = List[Int](length=len(b) + 1, fill=0)
    var curr = List[Int](length=len(b) + 1, fill=0)
    for i in range(len(a)):
        curr[0] = 0
        for j in range(len(b)):
            if a[i] == b[j]:
                curr[j + 1] = prev[j] + 1
            else:
                curr[j + 1] = max(prev[j + 1], curr[j])
        for k in range(len(b) + 1):
            var t = prev[k]
            prev[k] = curr[k]
            curr[k] = t
    return prev[len(b)]


def slice_mask(chars: List[UInt32]) -> UInt64:
    var m: UInt64 = 0
    for i in range(len(chars)):
        m |= char_bit(chars[i])
    return m


def next_u64(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def lower_bytes(s: String) -> List[UInt32]:
    """ASCII-lowercased bytes widened to scalars."""
    var out = List[UInt32]()
    var v = SV.of(s)
    for i in range(v.n):
        var b = v.at(i)
        if b >= 65 and b <= 90:
            b += 32
        out.append(UInt32(b))
    return out^


# ---------------------------------------------------------------------------------------------
# first-byte index
# ---------------------------------------------------------------------------------------------


struct Row(Copyable, Movable):
    var stem: String
    var flags: List[Flag]

    def __init__(out self, stem: String, flags: List[Flag]):
        self.stem = stem
        self.flags = flags.copy()


def flag_lists_eq(a: List[List[Flag]], b: List[List[Flag]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if len(a[i]) != len(b[i]):
            return False
        for k in range(len(a[i])):
            if a[i][k] != b[i][k]:
                return False
    return True


def test_first_byte_index_matches_unindexed_partition_point_and_handles_empty() raises:
    var dic = String(
        "10\nzebra/Z\napple/A\napple/B\napricot\n\u00dfeta\n\u00e9clair\n\u0130stanbul\n\u043f\u0440\u0438\u0432\u0435\u0442\n"
    )
    var no_alias = List[Int]()
    var no_ignore = List[UInt32]()
    var idx = Dict[String, Int]()
    var wl = WordList.parse(SV.of(dic), FlagMode.Short, no_alias, no_ignore, FlagSetPool(), idx)
    wl.add_line(SV.of(String("added/C")), FlagMode.Short, no_alias, no_ignore)
    wl.add_line(SV.of(String("apple/D")), FlagMode.Short, no_alias, no_ignore)

    def_len(wl, String(""), 0)
    def_len(wl, String("q"), 0)
    def_len(wl, String("added"), 3)
    def_len(wl, String("missing"), 0)
    def_len(wl, String("a"), 3)
    def_len(wl, String("\u00df"), 2)
    def_len(wl, String("\u0130"), 1)

    # Base entries then added entries in `(stem, flag_idx)` order; `apple/D` and `added/C` are runtime additions.
    var base_rows = List[Row]()
    var added_rows = List[Row]()
    var arena = wl.arena.view()
    for i in range(len(wl.entries)):
        var e = wl.entries[i]
        base_rows.append(Row(arena.sub(e.offset, e.offset + e.len).to_string(), wl.flags.get(e.flag_idx)))
    var aarena = wl.added_arena.view()
    for i in range(len(wl.added_entries)):
        var e = wl.added_entries[i]
        added_rows.append(Row(aarena.sub(e.offset, e.offset + e.len).to_string(), wl.flags.get(e.flag_idx)))
    # The two runtime additions sit in `added_entries`; everything else in the base table.
    assert_equal(len(added_rows), 2)
    assert_equal(len(base_rows), 8 - 0)

    var probes = List[String]()
    probes.append("")
    probes.append("a")
    probes.append("apple")
    probes.append("apricot")
    probes.append("app")
    probes.append("added")
    probes.append("zebra")
    probes.append("missing")
    probes.append("\u00df" + "eta")
    probes.append("\u00e9clair")
    probes.append("\u0130stanbul")
    probes.append("\u043f\u0440\u0438\u0432\u0435\u0442")
    probes.append("\u007f")
    probes.append("\U0001f980")
    for pi in range(len(probes)):
        var probe = probes[pi]
        var pv = SV.of(probe)
        var got = List[List[Flag]]()
        var rb = wl.find_base(pv)
        for i in range(rb[0], rb[1]):
            got.append(wl.flags.get(wl.entries[i].flag_idx))
        var ra = wl.find_added(pv)
        var got_added = List[List[Flag]]()
        for i in range(ra[0], ra[1]):
            got_added.append(wl.flags.get(wl.added_entries[i].flag_idx))
        var expected = List[List[Flag]]()
        for i in range(len(base_rows)):
            if base_rows[i].stem == probe:
                expected.append(base_rows[i].flags.copy())
        var expected_added = List[List[Flag]]()
        for i in range(len(added_rows)):
            if added_rows[i].stem == probe:
                expected_added.append(added_rows[i].flags.copy())
        assert_true(flag_lists_eq(got, expected), probe)
        assert_true(flag_lists_eq(got_added, expected_added), probe)

    var idx2 = Dict[String, Int]()
    var empty = WordList.parse(SV.of(String("0\n")), FlagMode.Short, no_alias, no_ignore, FlagSetPool(), idx2)
    var e0 = empty.base_bucket(SV.of(String("")))
    var e1 = empty.base_bucket(SV.of(String("x")))
    assert_true(e0[0] >= e0[1])
    assert_true(e1[0] >= e1[1])
    var r0 = empty.find_base(SV.of(String("")))
    var r1 = empty.find_added(SV.of(String("")))
    assert_true(r0[0] >= r0[1] and r1[0] >= r1[1])


def def_len(wl: WordList, w: String, expected: Int) raises:
    var r = wl.base_bucket(SV.of(w))
    assert_equal(r[1] - r[0], expected, w)


# ---------------------------------------------------------------------------------------------
# parse_dic_line vs. char-by-char reference
# ---------------------------------------------------------------------------------------------


struct DicRes(Copyable, Movable):
    var err: Bool
    var err_line: Int
    var stem: String
    var flags: List[Flag]
    var alias: Int

    def __init__(out self):
        self.err = False
        self.err_line = 0
        self.stem = String()
        self.flags = List[Flag]()
        self.alias = -1


def res_eq(a: DicRes, b: DicRes) -> Bool:
    if a.err != b.err:
        return False
    if a.err:
        return a.err_line == b.err_line
    if a.stem != b.stem or a.alias != b.alias or len(a.flags) != len(b.flags):
        return False
    for i in range(len(a.flags)):
        if a.flags[i] != b.flags[i]:
            return False
    return True


def starts_morph_tag_ref(s: SV) -> Bool:
    var t = s.trim_ascii_start()
    return t.n >= 3 and is_ascii_lower(t.at(0)) and is_ascii_lower(t.at(1)) and t.at(2) == 58


def contains_ch(v: List[UInt32], c: UInt32) -> Bool:
    for i in range(len(v)):
        if v[i] == c:
            return True
    return False


def parse_dic_line_ref(
    line: String, mode: FlagMode, aliases: List[Int], ignore: List[UInt32], line_no: Int
) -> DicRes:
    var res = DicRes()
    var lv = SV.of(line)
    var head = lv
    for i in range(lv.n):
        if lv.at(i) == 9:
            head = lv.upto(i)
            break
    var stem = Buf()
    var escaped = False
    var slash_pos = -1
    var idx = 0
    while idx < head.n:
        var cl = utf8_len(head.at(idx))
        var ch = head.cp_at(idx)
        if escaped:
            if ch != 47 and ch != 92:
                stem.push_byte(92)
            stem.push_cp(ch)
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
        if ch == 32 and starts_morph_tag_ref(head.from_(idx + 1)):
            break
        stem.push_cp(ch)
        idx += cl
    if escaped:
        stem.push_byte(92)
    while stem.len() > 0 and stem.view().at(stem.len() - 1) == 32:
        _ = stem.pop_byte()
    if len(ignore) > 0:
        var kept = Buf()
        var sv = stem.view()
        var i = 0
        while i < sv.n:
            var cl = utf8_len(sv.at(i))
            if not contains_ch(ignore, sv.cp_at(i)):
                kept.push_sv(sv.sub(i, i + cl))
            i += cl
        res.stem = kept.to_string()
        stem.keep()
    else:
        res.stem = stem.to_string()
    if res.stem.byte_length() == 0:
        return res^
    if slash_pos >= 0:
        var after = head.from_(slash_pos + 1)
        var tok = after
        for i in range(after.n):
            if after.at(i) == 32:
                tok = after.upto(i)
                break
        try:
            var a = decode_flags_or_alias(mode, aliases, tok, line_no, res.flags)
            if a:
                res.alias = a.value()
        except e:
            res.err = True
            res.err_line = e.line
    return res^


def test_parse_dic_line_fast_path_matches_reference_across_escapes_and_morph_tags() raises:
    var cases = List[String]()
    cases.append("")
    cases.append(" ")
    cases.append("   ")
    cases.append("/")
    cases.append(" /S")
    cases.append("plain")
    cases.append("plain/AB")
    cases.append("plain   ")
    cases.append("plain   /AB")
    cases.append("plain/AB po:noun")
    cases.append("plain po:noun")
    cases.append("plain  st:root")
    cases.append("plain po:noun/AB")
    cases.append("plain po:noun \\x")
    cases.append("multi word")
    cases.append("multi word/S")
    cases.append("multi word po:verb")
    cases.append("caf\u00e9/S")
    cases.append("a\\/b/S")
    cases.append("a\\\\b/S")
    cases.append("a\\b/S")
    cases.append("a\\")
    cases.append("a\\ po:noun")
    cases.append("foo\\bar/S\tpo:noun")
    cases.append("foo/S\tst:bar")
    cases.append("foo\tpo:noun")
    cases.append("a/\\S")
    cases.append("123/4")
    cases.append("x y:notmorph/S")
    cases.append("x AB:notmorph/S")
    cases.append("x a:/S")
    cases.append("x ab:/S")
    cases.append("  lead  ")
    cases.append("re'entry/S")
    cases.append("foo   po:noun")
    cases.append("foo/S   trailing")
    cases.append("foo\\")
    var aliases = List[Int]()
    aliases.append(1)
    aliases.append(2)
    var no_alias = List[Int]()
    var ign_none = List[UInt32]()
    var ign_some = List[UInt32]()
    ign_some.append(39)
    ign_some.append(101)
    var stem_buf = Buf()
    var flag_buf = List[Flag]()
    for ci in range(len(cases)):
        var line = cases[ci]
        for ig in range(2):
            for md in range(2):
                for ua in range(2):
                    var mode = FlagMode.Short if md == 0 else FlagMode.Utf8
                    var got = DicRes()
                    try:
                        var a = parse_dic_line(
                            SV.of(line),
                            mode,
                            aliases if ua == 1 else no_alias,
                            ign_some if ig == 1 else ign_none,
                            7,
                            stem_buf,
                            flag_buf,
                        )
                        got.stem = stem_buf.to_string()
                        got.flags = flag_buf.copy()
                        if a:
                            got.alias = a.value()
                    except e:
                        got.err = True
                        got.err_line = e.line
                    var expected = parse_dic_line_ref(
                        line, mode, aliases if ua == 1 else no_alias, ign_some if ig == 1 else ign_none, 7
                    )
                    assert_true(res_eq(got, expected), line)


# ---------------------------------------------------------------------------------------------
# FlagSet
# ---------------------------------------------------------------------------------------------


def test_flag_set_handles_inline_and_overflow_boundaries() raises:
    var s = FlagSet()
    assert_true(s.is_empty())
    var targets = List[UInt32]()
    targets.append(0)
    targets.append(1)
    targets.append(63)
    targets.append(64)
    targets.append(127)
    targets.append(128)
    targets.append(255)
    targets.append(256)
    targets.append(257)
    targets.append(1024)
    targets.append(65535)
    targets.append(0x10FFFF)
    for k in range(len(targets)):
        var f = targets[len(targets) - 1 - k]
        s.insert(f)
        s.insert(f)
    assert_false(s.is_empty())
    var probes = List[UInt32]()
    probes.append(0)
    probes.append(1)
    probes.append(2)
    probes.append(62)
    probes.append(63)
    probes.append(64)
    probes.append(65)
    probes.append(127)
    probes.append(128)
    probes.append(254)
    probes.append(255)
    probes.append(256)
    probes.append(257)
    probes.append(512)
    probes.append(1024)
    probes.append(65534)
    probes.append(65535)
    probes.append(65536)
    probes.append(0x10FFFF)
    for i in range(len(probes)):
        assert_equal(s.contains(probes[i]), contains(targets, probes[i]), String(probes[i]))
    var cloned = s.copy()
    for i in range(len(targets)):
        assert_true(cloned.contains(targets[i]))
    var high_only = FlagSet()
    high_only.insert(256)
    assert_false(high_only.is_empty())
    assert_true(high_only.contains(256))
    assert_false(high_only.contains(0))


# ---------------------------------------------------------------------------------------------
# ngram bounds / ASCII path / LCS
# ---------------------------------------------------------------------------------------------


def test_ngram_bounds_ascii_path_and_lcs_match_reference() raises:
    var long_a = rep(String("AbCdEf"), 14)
    var long_b = rep(String("aBcDeX"), 15)
    var ascii_words = List[String]()
    ascii_words.append("")
    ascii_words.append("a")
    ascii_words.append("A")
    ascii_words.append("ab")
    ascii_words.append("aa")
    ascii_words.append("abc")
    ascii_words.append("TOMMOROW")
    ascii_words.append("tomorrow")
    ascii_words.append("dissapoint")
    ascii_words.append("disappoint")
    ascii_words.append("a!b")
    ascii_words.append("a!!")
    ascii_words.append("axbxcxd")
    ascii_words.append("abcd")
    ascii_words.append("zzzzzz")
    ascii_words.append("\u0000@\u007f")
    ascii_words.append(long_a)
    ascii_words.append(long_b)
    for ni in range(len(ascii_words)):
        var n_chars = lower_bytes(ascii_words[ni])
        var pre = NeedleNgrams.new(n_chars)
        for hi in range(len(ascii_words)):
            var h_raw = ascii_words[hi]
            var h_chars = lower_bytes(h_raw)
            var h_bits = ascii_lower_bits(SV.of(h_raw))
            assert_equal(ascii_bits_to_mask64(h_bits.lo, h_bits.hi), slice_mask(h_chars))
            var prev = List[Int](length=len(n_chars) + 1, fill=0)
            var curr = List[Int](length=len(n_chars) + 1, fill=0)
            assert_equal(lcs_len(h_chars, n_chars, prev, curr), lcs_ref(h_chars, n_chars))
            for mm in range(2):
                var any_mm = mm == 1
                var exact = ngram_3_ref(n_chars, h_chars, any_mm)
                assert_true(ngram_len_upper_bound(len(n_chars), len(h_chars), any_mm) >= exact)
                assert_equal(ngram_3(n_chars, pre, h_chars, slice_mask(h_chars), any_mm), exact)
                for fl in range(5):
                    var floor: Floor
                    var want = Optional[Int](exact)
                    if fl == 0:
                        floor = Floor.none()
                    else:
                        var f = exact + (fl - 3)
                        floor = Floor.some(f)
                        if not (exact > f):
                            want = None
                    var out_lower = List[UInt32]()
                    var got = ngram_3_ascii_above(n_chars, pre, SV.of(h_raw), h_bits, any_mm, floor, out_lower)
                    assert_equal(Bool(got), Bool(want))
                    if got:
                        assert_equal(got.value(), want.value())
                        assert_equal(len(out_lower), len(h_chars))
                        for k in range(len(h_chars)):
                            assert_equal(out_lower[k], h_chars[k])
                    var got2 = ngram_3_chars_bounded(n_chars, pre, h_chars, slice_mask(h_chars), any_mm, floor)
                    assert_equal(Bool(got2), Bool(want))
                    if got2:
                        assert_equal(got2.value(), want.value())

    var alphabet = List[UInt32]()
    alphabet.append(97)
    alphabet.append(98)
    alphabet.append(99)
    alphabet.append(100)
    alphabet.append(101)
    alphabet.append(120)
    alphabet.append(33)
    alphabet.append(0)
    alphabet.append(0xDF)
    alphabet.append(0xE9)
    alphabet.append(0x436)
    alphabet.append(0x4E2D)
    var seed: UInt64 = 0xCAFEBABEDEADBEEF
    for i in range(1500):
        var n_c = List[UInt32]()
        var h_c = List[UInt32]()
        var l1 = Int(next_u64(seed) % 24)
        var l2 = Int(next_u64(seed) % 24)
        for _ in range(l1):
            n_c.append(alphabet[Int(next_u64(seed) % UInt64(len(alphabet)))])
        for _ in range(l2):
            h_c.append(alphabet[Int(next_u64(seed) % UInt64(len(alphabet)))])
        var any_mm = (i & 1) == 1
        var exact = ngram_3_ref(n_c, h_c, any_mm)
        var max_n = min(min(l1, l2), 3)
        var pen = ngram_penalty(l1, l2, any_mm)
        assert_true(ngram_len_upper_bound(l1, l2, any_mm) >= exact)
        var m1 = 0
        for k in range(len(n_c)):
            if contains(h_c, n_c[k]):
                m1 += 1
        assert_true(ngram_unigram_upper_bound(m1, max(m1 - 1, 0), max(m1 - 2, 0), max_n, pen) >= exact)
        var pre = NeedleNgrams.new(n_c)
        var hm = slice_mask(h_c)
        assert_false(Bool(ngram_3_chars_bounded(n_c, pre, h_c, hm, any_mm, Floor.some(exact))))
        var r = ngram_3_chars_bounded(n_c, pre, h_c, hm, any_mm, Floor.some(exact - 1))
        assert_true(Bool(r))
        assert_equal(r.value(), exact)


# ---------------------------------------------------------------------------------------------
# root selection + phase 2B
# ---------------------------------------------------------------------------------------------


struct RootRow(Copyable, Movable):
    var score: Int
    var stem: String
    var flags: Int

    def __init__(out self, score: Int, stem: String, flags: Int):
        self.score = score
        self.stem = stem
        self.flags = flags


def pad2(i: Int) -> String:
    return String("0") + String(i) if i < 10 else String(i)


def select_roots_ref(d: Dictionary, conv: String) -> List[RootRow]:
    var input_lc = List[UInt32]()
    var input_mask = fold_lowercase(SV.of(conv), input_lc)
    var min_shared = 2 if len(input_lc) >= 3 else 1
    var roots = List[RootRow]()
    var stem_lc = List[UInt32]()
    for pass_ in range(2):
        var n = len(d.core.words.added_entries) if pass_ == 0 else len(d.core.words.entries)
        var arena = d.core.words.added_arena.view() if pass_ == 0 else d.core.words.arena.view()
        for i in range(n):
            var e = d.core.words.added_entries[i] if pass_ == 0 else d.core.words.entries[i]
            var stem = arena.sub(e.offset, e.offset + e.len)
            var flags = e.flag_idx
            if (
                stem.n == 0
                or stem.n > MAX_SUGGEST_CHARS * 4
                or d.core.is_forbidden(flags)
                or d.core.is_nosuggest(flags)
                or d.core.is_onlyincompound(flags)
            ):
                continue
            var stem_mask = fold_lowercase(stem, stem_lc)
            if (
                len(stem_lc) == 0
                or len(stem_lc) > MAX_SUGGEST_CHARS
                or (input_mask & stem_mask).reduce_bit_count() < min_shared
            ):
                continue
            var score = ngram_3_ref(input_lc, stem_lc, False)
            if score > 0:
                # insert_top with strictly-greater ordering, cap MAX_NGRAM_ROOTS
                if len(roots) >= MAX_NGRAM_ROOTS and not (score > roots[MAX_NGRAM_ROOTS - 1].score):
                    continue
                if len(roots) == MAX_NGRAM_ROOTS:
                    _ = roots.pop()
                var pos = len(roots)
                while pos > 0 and score > roots[pos - 1].score:
                    pos -= 1
                roots.insert(pos, RootRow(score, stem.to_string(), flags))
    return roots^


def run_select_roots(d: Dictionary, conv: String) -> List[RootRow]:
    var input_lc = List[UInt32]()
    var input_mask = fold_lowercase(SV.of(conv), input_lc)
    var pre = NeedleNgrams.new(input_lc)
    var raw = select_ngram_roots(d.core, input_lc, SV.of(conv).is_ascii(), input_mask, pre)
    var out = List[RootRow]()
    for i in range(len(raw)):
        out.append(RootRow(raw[i].score, raw[i].stem.to_string(), raw[i].flags))
    return out^


def roots_eq(a: List[RootRow], b: List[RootRow]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].score != b[i].score or a[i].stem != b[i].stem or a[i].flags != b[i].flags:
            return False
    return True


def test_select_roots_ties_and_phase2b_affixes_match_reference() raises:
    var dic = String("120\n")
    for i in range(90):
        dic += String("t") + pad2(i) + String("mmorow\n")
    dic += String("a\n\u00df\nstra\u00dfe\ncaf\u00e9\n\u0130stanbul\n\u043f\u0440\u0438\u0432\u0435\u0442\n")
    var over = rep(String("t"), MAX_SUGGEST_CHARS + 3)
    dic += over
    dic += String("\nforbidden_word/F\n")
    var dict = dnew(String("SET UTF-8\nFORBIDDENWORD F\n"), dic)
    dadd(dict, String("forbidden_word"))
    dadd(dict, String("t00mmorow"))

    var qs = List[String]()
    qs.append("tommorow")
    qs.append("a")
    qs.append("caf\u00e9")
    qs.append("strasse")
    qs.append("\u0130stanbul")
    qs.append("\u043f\u0440\u0438\u0435\u0435\u0442")
    qs.append("a!b")
    qs.append("a!!")
    for i in range(len(qs)):
        assert_true(roots_eq(run_select_roots(dict, qs[i]), select_roots_ref(dict, qs[i])), qs[i])

    # NgramScorer top-64 pruning retains identical top scores when saturated.
    var needle_chars = cps(String("tommorow"))
    var pre = NeedleNgrams.new(needle_chars)
    var scorer = NgramScorer(needle_chars, pre^)
    for i in range(100):
        var w = String("t") + pad2(i) + String("mmorow")
        scorer.consider(SV.of(w))
    scorer.consider(SV.of(String("tomorrow")))
    assert_equal(len(scorer.scored), 64)
    assert_equal(scorer.scored[0].word, String("tomorrow"))
    assert_equal(scorer.scored[1].word, String("t00mmorow"))

    # CIRCUMFIX + NEEDAFFIX + continuation flags with FLAG num spanning < 256 and >= 256.
    var aff = String(
        "SET UTF-8\nFLAG num\nCIRCUMFIX 65535\nNEEDAFFIX 255\n"
        "PFX 0 Y 1\nPFX 0 0 ge/65535 .\nSFX 256 Y 1\nSFX 256 0 t/65535 .\n"
        "PFX 10 Y 1\nPFX 10 0 un/300 .\nSFX 300 Y 1\nSFX 300 0 able .\n"
    )
    var adict = dnew(aff, String("2\nmach/0,255,256\nread/10\n"))
    assert_true(not chk(adict, String("mach")) and not chk(adict, String("gemach")) and not chk(adict, String("macht")))
    assert_true(chk(adict, String("gemacht")) and chk(adict, String("unreadable")))
    var outs = List[String]()
    sug(adict, String("gmaxht"), outs)
    var e1 = List[String]()
    e1.append("gemacht")
    assert_true(eq_list(outs, e1))
    sug(adict, String("unradxble"), outs)
    var e2 = List[String]()
    e2.append("unreadable")
    assert_true(eq_list(outs, e2))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
