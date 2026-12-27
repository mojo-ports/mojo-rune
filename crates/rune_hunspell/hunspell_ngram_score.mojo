# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest/ngram/score.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""N-gram similarity scoring, upper-bound pruning, candidate ranking, and compact affix flag sets.

Rust keeps separate `u8` / `char` variants of each scorer; they all return the same exact-or-`None`
result, so here one `UInt32` implementation serves both (an ASCII byte and its scalar are equal).
"""

from rune_hunspell.hunspell_case import lower_map
from rune_hunspell.hunspell_flags import Flag
from rune_hunspell.hunspell_suggest_ctx import MAX_SUGGEST_CHARS
from rune_hunspell.hunspell_util import SV, utf8_len

comptime MAX_NGRAM_BYTES = MAX_SUGGEST_CHARS * 4
comptime MAX_NGRAM_CANDIDATES = 2_048
comptime MAX_NGRAM_SCORED = 64


struct FlagSet(Copyable, Movable):
    """Compact set of flags: inline 256-bit bitset for flags `< 256`, sorted overflow list above."""

    var low: SIMD[DType.uint64, 4]
    var high: List[Flag]

    def __init__(out self):
        self.low = SIMD[DType.uint64, 4](0)
        self.high = List[Flag]()

    def is_empty(self) -> Bool:
        return (self.low[0] | self.low[1] | self.low[2] | self.low[3]) == 0 and len(self.high) == 0

    def insert(mut self, flag: Flag):
        if flag < 256:
            var w = Int(flag >> 6)
            self.low[w] = self.low[w] | (UInt64(1) << UInt64(flag & 63))
            return
        var lo = 0
        var hi = len(self.high)
        while lo < hi:
            var m = lo + (hi - lo) // 2
            if self.high[m] == flag:
                return
            if self.high[m] < flag:
                lo = m + 1
            else:
                hi = m
        self.high.insert(lo, flag)

    def contains(self, flag: Flag) -> Bool:
        if flag < 256:
            return (self.low[Int(flag >> 6)] & (UInt64(1) << UInt64(flag & 63))) != 0
        var lo = 0
        var hi = len(self.high)
        while lo < hi:
            var m = lo + (hi - lo) // 2
            if self.high[m] == flag:
                return True
            if self.high[m] < flag:
                lo = m + 1
            else:
                hi = m
        return False


@always_inline
def char_bit(ch: UInt32) -> UInt64:
    return UInt64(1) << UInt64(ch & 63)


@always_inline
def ascii_bits_to_mask64(lo: UInt64, hi: UInt64) -> UInt64:
    """Folds a 128-bit ASCII byte mask into the exact 64-bit `char_bit` mask."""
    return lo | hi


struct AsciiBits(Copyable, ImplicitlyCopyable):
    """128-bit presence mask over the ASCII-lowercased bytes of an ASCII slice (Rust `u128`)."""

    var lo: UInt64
    var hi: UInt64

    def __init__(out self, lo: UInt64, hi: UInt64):
        self.lo = lo
        self.hi = hi

    @always_inline
    def has(self, cp: UInt32) -> Bool:
        if cp >= 128:
            return False
        if cp < 64:
            return ((self.lo >> UInt64(cp)) & 1) != 0
        return ((self.hi >> UInt64(cp - 64)) & 1) != 0


def ascii_lower_bits(s: SV) -> AsciiBits:
    var lo: UInt64 = 0
    var hi: UInt64 = 0
    for i in range(s.n):
        var b = s.at(i)
        if b >= 65 and b <= 90:
            b += 32
        if b < 64:
            lo |= UInt64(1) << UInt64(b)
        else:
            hi |= UInt64(1) << UInt64(b - 64)
    return AsciiBits(lo, hi)


def ascii_char_mask(s: SV) -> UInt64:
    var b = ascii_lower_bits(s)
    return b.lo | b.hi


@always_inline
def bigram_bit_u32(a: UInt32, b: UInt32) -> UInt64:
    var h = (UInt64(a) * 0x9E3779B185EBCA87) ^ (UInt64(b) * 0xC2B2AE3D27D4EB4F)
    return UInt64(1) << (h >> 58)


@always_inline
def trigram_bit_u32(a: UInt32, b: UInt32, c: UInt32) -> UInt64:
    var h = (UInt64(a) * 0x9E3779B185EBCA87) ^ (UInt64(b) * 0xC2B2AE3D27D4EB4F) ^ (UInt64(c) * 0x165667B19E3779F9)
    return UInt64(1) << (h >> 58)


struct NeedleNgrams(Copyable, Movable):
    """Per-position 64-bit bloom bits for 2-grams and 3-grams of a lowercase needle up to `MAX_SUGGEST_CHARS`.

    `valid == False` stands for Rust `None` (needle longer than `MAX_SUGGEST_CHARS`).
    """

    var valid: Bool
    var len: Int
    var bi_bits: List[UInt64]
    var tri_bits: List[UInt64]

    def __init__(out self):
        self.valid = False
        self.len = 0
        self.bi_bits = List[UInt64]()
        self.tri_bits = List[UInt64]()

    @staticmethod
    def new(needle: List[UInt32]) -> NeedleNgrams:
        var t = NeedleNgrams()
        if len(needle) > MAX_SUGGEST_CHARS:
            return t^
        t.valid = True
        t.len = len(needle)
        t.bi_bits = List[UInt64](length=MAX_SUGGEST_CHARS, fill=0)
        t.tri_bits = List[UInt64](length=MAX_SUGGEST_CHARS, fill=0)
        for i in range(len(needle) - 1):
            t.bi_bits[i] = bigram_bit_u32(needle[i], needle[i + 1])
        for i in range(len(needle) - 2):
            t.tri_bits[i] = trigram_bit_u32(needle[i], needle[i + 1], needle[i + 2])
        return t^


@always_inline
def ngram_penalty(l1: Int, l2: Int, any_mismatch: Bool) -> Int:
    """`max(diff - 2, 0)` length-mismatch penalty used by `ngram_3`."""
    var diff: Int
    if any_mismatch:
        diff = l2 - l1 if l2 >= l1 else l1 - l2
    else:
        diff = l2 - l1
    return max(diff - 2, 0)


@always_inline
def max_raw_for_len(l1: Int, max_n: Int) -> Int:
    if max_n == 0:
        return 0
    if max_n == 1:
        return l1
    if max_n == 2:
        return 2 * l1 - 1
    return 3 * l1 - 3


@always_inline
def ngram_len_upper_bound(l1: Int, l2: Int, any_mismatch: Bool) -> Int:
    return max_raw_for_len(l1, min(min(l1, l2), 3)) - ngram_penalty(l1, l2, any_mismatch)


@always_inline
def ngram_unigram_upper_bound(m1: Int, adj2: Int, adj3: Int, max_n: Int, penalty: Int) -> Int:
    var s: Int
    if max_n == 0:
        s = 0
    elif max_n == 1:
        s = m1
    elif max_n == 2:
        s = m1 + adj2
    else:
        s = m1 + adj2 + adj3
    return s - penalty


struct Floor(Copyable, ImplicitlyCopyable):
    """`Option<i32>` floor: a score must be strictly greater than `value` when `has` is set."""

    var has: Bool
    var value: Int

    @always_inline
    def __init__(out self, has: Bool, value: Int = 0):
        self.has = has
        self.value = value

    @staticmethod
    def none() -> Floor:
        return Floor(False, 0)

    @staticmethod
    def some(v: Int) -> Floor:
        return Floor(True, v)


@always_inline
def matches_floor(score: Int, floor: Floor) -> Optional[Int]:
    if floor.has and score <= floor.value:
        return None
    return score


struct HayInfo(Copyable, ImplicitlyCopyable):
    """How a haystack answers `may_contain(ch)` (cheap necessary condition for a scalar to occur)."""

    var all_ascii: Bool
    var ascii_bits: AsciiBits
    var mask: UInt64
    var ascii_only_filter: Bool
    """True: only the ASCII bit set decides (haystack known ASCII); False: use the generic fold mask."""

    def __init__(out self, all_ascii: Bool, ascii_bits: AsciiBits, mask: UInt64, ascii_only_filter: Bool):
        self.all_ascii = all_ascii
        self.ascii_bits = ascii_bits
        self.mask = mask
        self.ascii_only_filter = ascii_only_filter

    @always_inline
    def may(self, ch: UInt32) -> Bool:
        if ch < 128:
            return self.ascii_bits.has(ch)
        if self.ascii_only_filter:
            return False
        return (not self.all_ascii) and (self.mask & char_bit(ch)) != 0


def _contains_cp(h: List[UInt32], ch: UInt32) -> Bool:
    for k in range(len(h)):
        if h[k] == ch:
            return True
    return False


def _windows_any2(h: List[UInt32], a: UInt32, b: UInt32) -> Bool:
    for k in range(len(h) - 1):
        if h[k] == a and h[k + 1] == b:
            return True
    return False


def _windows_any3(h: List[UInt32], a: UInt32, b: UInt32, c: UInt32) -> Bool:
    for k in range(len(h) - 2):
        if h[k] == a and h[k + 1] == b and h[k + 2] == c:
            return True
    return False


def score_bi_tri(
    needle: List[UInt32],
    pre: NeedleNgrams,
    haystack: List[UInt32],
    m1: Int,
    adj3: Int,
    want_tri: Bool,
    penalty: Int,
    floor: Floor,
    hay: HayInfo,
) -> Optional[Int]:
    """Finishes `n = 2` and `n = 3` scoring once the unigram pass cleared the floor bound."""
    var use_pre = pre.valid and pre.len == len(needle)
    var bi_mask: UInt64 = 0
    var tri_mask: UInt64 = 0
    var prev2: UInt32 = 0
    var prev1: UInt32 = 0
    for i in range(len(haystack)):
        var cur = haystack[i]
        if i >= 1:
            bi_mask |= bigram_bit_u32(prev1, cur)
            if i >= 2 and want_tri:
                tri_mask |= trigram_bit_u32(prev2, prev1, cur)
        prev2 = prev1
        prev1 = cur
    var m2 = 0
    for idx in range(len(needle) - 1):
        var a = needle[idx]
        var b = needle[idx + 1]
        if hay.may(a) and hay.may(b):
            var bit = pre.bi_bits[idx] if use_pre else bigram_bit_u32(a, b)
            if (bi_mask & bit) != 0 and _windows_any2(haystack, a, b):
                m2 += 1
    var score = m1 + m2
    if m2 == 0 or not want_tri:
        return matches_floor(score - penalty, floor)
    if floor.has and score + min(adj3, m2 - 1) - penalty <= floor.value:
        return None
    var m3 = 0
    for idx in range(len(needle) - 2):
        var a = needle[idx]
        var b = needle[idx + 1]
        var c = needle[idx + 2]
        if hay.may(a) and hay.may(b) and hay.may(c):
            var bit = pre.tri_bits[idx] if use_pre else trigram_bit_u32(a, b, c)
            if (tri_mask & bit) != 0 and _windows_any3(haystack, a, b, c):
                m3 += 1
    return matches_floor(score + m3 - penalty, floor)


def fold_lowercase(s: SV, mut out: List[UInt32]) -> UInt64:
    """Writes the Unicode lowercase scalars of `s` into `out` and returns their 64-bit presence mask.

    Stops once `len(out) > MAX_SUGGEST_CHARS`; callers must reject that case."""
    out.clear()
    var mask: UInt64 = 0
    var i = 0
    while i < s.n:
        var b0 = s.at(i)
        var m = lower_map(s.cp_at(i))
        for k in range(m.n):
            if len(out) > MAX_SUGGEST_CHARS:
                return 0
            var lc = m.get(k)
            out.append(lc)
            mask |= char_bit(lc)
        i += utf8_len(b0)
    return mask


def ngram_3_with(
    needle: List[UInt32],
    pre: NeedleNgrams,
    haystack: List[UInt32],
    hay: HayInfo,
    any_mismatch: Bool,
    floor: Floor,
) -> Optional[Int]:
    """Exact `ngram_3` score when strictly greater than `floor` (always when `floor` is `None`)."""
    var l1 = len(needle)
    var l2 = len(haystack)
    var max_n = min(min(l1, l2), 3)
    var penalty = ngram_penalty(l1, l2, any_mismatch)
    if matches_floor(max_raw_for_len(l1, max_n) - penalty, floor) is None:
        return None
    if max_n == 0:
        return matches_floor(-penalty, floor)
    var m1 = 0
    var adj2 = 0
    var adj3 = 0
    var run = 0
    for i in range(l1):
        var ch = needle[i]
        var has = hay.may(ch) and (ch < 128 or _contains_cp(haystack, ch))
        if has:
            m1 += 1
            run += 1
            if run >= 2:
                adj2 += 1
            if run >= 3:
                adj3 += 1
        else:
            run = 0
    if floor.has and ngram_unigram_upper_bound(m1, adj2, adj3, max_n, penalty) <= floor.value:
        return None
    if max_n < 2 or adj2 == 0:
        return matches_floor(m1 - penalty, floor)
    return score_bi_tri(needle, pre, haystack, m1, adj3, max_n >= 3 and adj3 > 0, penalty, floor, hay)


def hay_info_chars(haystack: List[UInt32], hay_mask: UInt64) -> HayInfo:
    """`ngram_3_chars_bounded` filter: ASCII bits of the haystack plus the 64-bit fold mask for the rest."""
    var all_ascii = True
    var lo: UInt64 = 0
    var hi: UInt64 = 0
    for i in range(len(haystack)):
        var cp = haystack[i]
        if cp < 128:
            if cp < 64:
                lo |= UInt64(1) << UInt64(cp)
            else:
                hi |= UInt64(1) << UInt64(cp - 64)
        else:
            all_ascii = False
    return HayInfo(all_ascii, AsciiBits(lo, hi), hay_mask, False)


def hay_info_ascii(hay_bits: AsciiBits) -> HayInfo:
    return HayInfo(True, hay_bits, 0, True)


def ngram_3(
    needle: List[UInt32], pre: NeedleNgrams, haystack: List[UInt32], hay_mask: UInt64, any_mismatch: Bool
) -> Int:
    var r = ngram_3_with(needle, pre, haystack, hay_info_chars(haystack, hay_mask), any_mismatch, Floor.none())
    if r:
        return r.value()
    return -2147483648


def ngram_3_chars_bounded(
    needle: List[UInt32],
    pre: NeedleNgrams,
    haystack: List[UInt32],
    hay_mask: UInt64,
    any_mismatch: Bool,
    floor: Floor,
) -> Optional[Int]:
    return ngram_3_with(needle, pre, haystack, hay_info_chars(haystack, hay_mask), any_mismatch, floor)


def lower_ascii_widen(src: SV, mut out: List[UInt32]):
    out.clear()
    for i in range(src.n):
        var b = src.at(i)
        if b >= 65 and b <= 90:
            b += 32
        out.append(UInt32(b))


def ngram_3_ascii_above(
    needle: List[UInt32],
    pre: NeedleNgrams,
    hay_raw: SV,
    hay_bits: AsciiBits,
    any_mismatch: Bool,
    floor: Floor,
    mut out_lower: List[UInt32],
) -> Optional[Int]:
    """Scores `needle` against raw ASCII `hay_raw`; on `Some` `out_lower` holds the lowercased hay scalars."""
    var l1 = len(needle)
    var l2 = hay_raw.n
    var max_n = min(min(l1, l2), 3)
    var penalty = ngram_penalty(l1, l2, any_mismatch)
    if matches_floor(max_raw_for_len(l1, max_n) - penalty, floor) is None:
        return None
    lower_ascii_widen(hay_raw, out_lower)
    return ngram_3_with(needle, pre, out_lower, hay_info_ascii(hay_bits), any_mismatch, floor)


def lcs_len(a: List[UInt32], b: List[UInt32], mut prev: List[Int], mut curr: List[Int]) -> Int:
    """Longest common subsequence length of `a` and `b` using two caller-owned rows of length >= `len(b) + 1`."""
    var row_len = len(b) + 1
    for k in range(row_len):
        prev[k] = 0
    for i in range(len(a)):
        var ca = a[i]
        curr[0] = 0
        for j in range(len(b)):
            if ca == b[j]:
                curr[j + 1] = prev[j] + 1
            else:
                curr[j + 1] = max(prev[j + 1], curr[j])
        # swap rows
        for k in range(row_len):
            var t = prev[k]
            prev[k] = curr[k]
            curr[k] = t
    return prev[len(b)]


def rank_score(
    needle: List[UInt32],
    cand: List[UInt32],
    ng: Int,
    worst: Floor,
    mut prev: List[Int],
    mut curr: List[Int],
) -> Optional[Int]:
    var lcp = 0
    var lim = min(min(len(needle), len(cand)), 2)
    while lcp < lim and needle[lcp] == cand[lcp]:
        lcp += 1
    var rcp = 0
    while rcp < lim and needle[len(needle) - 1 - rcp] == cand[len(cand) - 1 - rcp]:
        rcp += 1
    var diff = len(needle) - len(cand)
    if diff < 0:
        diff = -diff
    var base = 2 * ng - diff + lcp + rcp
    var max_lcs = min(len(needle), len(cand))
    if worst.has and base + 2 * max_lcs <= worst.value:
        return None
    return matches_floor(base + 2 * lcs_len(cand, needle, prev, curr), worst)


struct ScoredCand(Copyable, Movable):
    var score: Int
    var word: String

    def __init__(out self, score: Int, word: String):
        self.score = score
        self.word = word


struct NgramScorer(Movable):
    """Bounded Phase-2B candidate ranker retaining the top `MAX_NGRAM_SCORED` unique surface forms."""

    var input_lc: List[UInt32]
    var needle_ngrams: NeedleNgrams
    var cand_lc: List[UInt32]
    var lcs_prev: List[Int]
    var lcs_curr: List[Int]
    var scored: List[ScoredCand]
    var candidates: Int

    def __init__(out self, input_lc: List[UInt32], var needle_ngrams: NeedleNgrams):
        self.input_lc = input_lc.copy()
        self.needle_ngrams = needle_ngrams^
        self.cand_lc = List[UInt32]()
        self.lcs_prev = List[Int](length=MAX_SUGGEST_CHARS + 1, fill=0)
        self.lcs_curr = List[Int](length=MAX_SUGGEST_CHARS + 1, fill=0)
        self.scored = List[ScoredCand]()
        self.candidates = 0

    @always_inline
    def is_full(self) -> Bool:
        return self.candidates >= MAX_NGRAM_CANDIDATES

    def ng_floor(self, cand_len: Int, worst: Floor) -> Int:
        if not worst.has:
            return 1
        var l1 = len(self.input_lc)
        var min_len = min(l1, cand_len)
        var d = l1 - cand_len
        if d < 0:
            d = -d
        var rhs = worst.value - 2 * min_len + d - 2 * min(min_len, 2)
        # rhs.div_euclid(2)
        var q = rhs // 2
        return max(1, q)

    def consider(mut self, word: SV):
        if self.is_full() or word.n == 0 or word.n > MAX_NGRAM_BYTES:
            return
        self.candidates += 1
        var worst = Floor.none()
        if len(self.scored) >= MAX_NGRAM_SCORED:
            worst = Floor.some(self.scored[MAX_NGRAM_SCORED - 1].score)
        var ng: Optional[Int]
        if word.is_ascii():
            var l2 = word.n
            var floor = self.ng_floor(l2, worst)
            if l2 > MAX_SUGGEST_CHARS or ngram_len_upper_bound(len(self.input_lc), l2, True) <= floor:
                return
            ng = ngram_3_ascii_above(
                self.input_lc,
                self.needle_ngrams,
                word,
                ascii_lower_bits(word),
                True,
                Floor.some(floor),
                self.cand_lc,
            )
        else:
            var mask = fold_lowercase(word, self.cand_lc)
            if len(self.cand_lc) == 0 or len(self.cand_lc) > MAX_SUGGEST_CHARS:
                return
            var floor2 = self.ng_floor(len(self.cand_lc), worst)
            ng = ngram_3_chars_bounded(
                self.input_lc, self.needle_ngrams, self.cand_lc, mask, True, Floor.some(floor2)
            )
        if not ng:
            return
        var score = rank_score(self.input_lc, self.cand_lc, ng.value(), worst, self.lcs_prev, self.lcs_curr)
        if not score:
            return
        var wstr = word.to_string()
        for k in range(len(self.scored)):
            if self.scored[k].word == wstr:
                return
        insert_top_scored(self.scored, MAX_NGRAM_SCORED, ScoredCand(score.value(), wstr))


def insert_top_scored(mut list: List[ScoredCand], cap: Int, var item: ScoredCand):
    """`insert_top` ordered by strictly greater score first, keeping at most `cap` elements."""
    if cap == 0:
        return
    if len(list) >= cap and not (item.score > list[cap - 1].score):
        return
    if len(list) == cap:
        _ = list.pop()
    var pos = len(list)
    while pos > 0 and item.score > list[pos - 1].score:
        pos -= 1
    list.insert(pos, item^)
