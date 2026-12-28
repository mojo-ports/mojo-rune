# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/suffix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Suffix array by prefix doubling, and longest-match search by binary search over it.

The Rust bucket seeding and LCP fast paths are not ported (correctness only): the suffix order is
unique, and the search below is the plain binary search that the bucketed path must agree with.
"""
from rune_patch.error import MSG_INPUT_TOO_LARGE

comptime MAX_INDEXED_LEN = 4294967294  # u32::MAX - 1


def _zeros(n: Int) -> List[Int]:
    var out = List[Int]()
    for _ in range(n):
        out.append(0)
    return out^


def _prefix_sums(mut counts: List[Int], count: Int):
    var sum = 0
    for i in range(count):
        var v = counts[i]
        counts[i] = sum
        sum += v


def _lcp(text: List[UInt8], tpos: Int, needle: List[UInt8], npos: Int) -> Int:
    var i = 0
    while tpos + i < len(text) and npos + i < len(needle) and text[tpos + i] == needle[npos + i]:
        i += 1
    return i


def _build(text: List[UInt8]) raises -> List[Int]:
    var n = len(text)
    if n == 0:
        return List[Int]()
    var sa = _zeros(n)
    if n == 1:
        sa[0] = 0
        return sa^
    var rank = _zeros(n)
    var tmp_rank = _zeros(n)
    var tmp_sa = _zeros(n)
    var cnt = _zeros(max(256, n) + 1)

    # Seed: byte classes, 1-based so 0 is the past-end sentinel.
    for b in text:
        cnt[Int(b)] += 1
    _prefix_sums(cnt, 256)
    for i in range(n):
        var b = Int(text[i])
        sa[cnt[b]] = i
        cnt[b] += 1
    rank[sa[0]] = 1
    var classes = 1
    for i in range(1, n):
        if text[sa[i]] != text[sa[i - 1]]:
            classes += 1
        rank[sa[i]] = classes
    if classes == n:
        return sa^

    var k = 1
    while k < n:
        # Order by second key rank[i + k] (rank 0 when past the end), directly from sa.
        var out = 0
        for i in range(n - k, n):
            tmp_sa[out] = i
            out += 1
        for idx in range(n):
            var pos = sa[idx]
            if pos >= k:
                tmp_sa[out] = pos - k
                out += 1
        # Stable counting sort by first key rank[i].
        var count_len = classes + 1
        for r in range(count_len):
            cnt[r] = 0
        for r in rank:
            cnt[r] += 1
        _prefix_sums(cnt, count_len)
        for t in range(n):
            var idx = tmp_sa[t]
            var r = rank[idx]
            sa[cnt[r]] = idx
            cnt[r] += 1
        # Recompute 1-based classes for the doubled prefix length.
        tmp_rank[sa[0]] = 1
        classes = 1
        for i in range(1, n):
            var prev = sa[i - 1]
            var cur = sa[i]
            var prev_second = rank[prev + k] if k < n - prev else 0
            var cur_second = rank[cur + k] if k < n - cur else 0
            if rank[cur] != rank[prev] or cur_second != prev_second:
                classes += 1
            tmp_rank[cur] = classes
        var swap_tmp = rank^
        rank = tmp_rank^
        tmp_rank = swap_tmp^
        if classes == n:
            break
        k = k * 2
    return sa^


struct SuffixArray(Movable):
    var text: List[UInt8]
    var sa: List[Int]

    def __init__(out self, var text: List[UInt8]) raises:
        if len(text) > MAX_INDEXED_LEN:
            raise Error(MSG_INPUT_TOO_LARGE)
        self.sa = _build(text)
        self.text = text^

    def longest_match(self, needle: List[UInt8], npos: Int) -> Tuple[Int, Int]:
        """Longest prefix of needle[npos:] occurring in text, as (position, length)."""
        if len(self.sa) == 0 or npos >= len(needle):
            return (0, 0)
        var n = len(self.sa)
        var lo = 0
        var hi = n - 1
        var lo_lcp = _lcp(self.text, self.sa[lo], needle, npos)
        if lo == hi:
            return (self.sa[lo], lo_lcp)
        var hi_lcp = _lcp(self.text, self.sa[hi], needle, npos)
        while hi - lo > 1:
            var mid = lo + (hi - lo) // 2
            var skip = min(lo_lcp, hi_lcp)
            var tpos = self.sa[mid]
            var lcp = skip + _lcp(self.text, tpos + skip, needle, npos + skip)
            # suffix < needle when the needle continues past lcp and the suffix ends or is smaller
            var less = npos + lcp < len(needle) and (
                tpos + lcp == len(self.text) or needle[npos + lcp] > self.text[tpos + lcp]
            )
            if less:
                lo = mid
                lo_lcp = lcp
            else:
                hi = mid
                hi_lcp = lcp
        if lo_lcp >= hi_lcp:
            return (self.sa[lo], lo_lcp)
        return (self.sa[hi], hi_lcp)
