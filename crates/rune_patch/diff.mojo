# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/diff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""bidiff 1.0.0 binary diff generation (bsdiff-style search over a suffix array).

Deviations (correctness only): the SWAR helpers are plain loops; `diff_matches` returns a List of
matches instead of calling back; the callback Translator API is not ported (diff_into uses the
direct translator); the Rust next_probe reuse and chunked scan are ported as written.
"""
from rune_patch.apply import MAGIC, VERSION
from rune_patch.error import MSG_INVALID_MATCH, MSG_INVALID_PARAMS
from rune_patch.suffix import SuffixArray
from rune_patch.varint import encode_i64, encode_u64


@fieldwise_init
struct Match(Copyable, ImplicitlyCopyable):
    var add_old_start: Int
    var add_new_start: Int
    var add_length: Int
    var copy_end: Int

    def copy_start(self) -> Int:
        return self.add_new_start + self.add_length


@fieldwise_init
struct DiffParams(Copyable, ImplicitlyCopyable):
    var sort_partitions: Int
    var has_chunk: Bool
    var scan_chunk_size: Int


def new_diff_params(sort_partitions: Int, has_chunk: Bool, scan_chunk_size: Int) raises -> DiffParams:
    if sort_partitions == 0 or (has_chunk and scan_chunk_size == 0):
        raise Error(MSG_INVALID_PARAMS)
    return DiffParams(sort_partitions, has_chunk, scan_chunk_size)


def default_diff_params() -> DiffParams:
    return DiffParams(1, False, 0)


def _slice(data: List[UInt8], start: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(data[start + i])
    return out^


def _sub_bytes(new: List[UInt8], npos: Int, old: List[UInt8], opos: Int, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((Int(new[npos + i]) - Int(old[opos + i]) + 256) % 256))
    return out^


def _zeros_bytes(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(0)
    return out^


def _validate_match(m: Match, old_len: Int, new_len: Int) raises:
    if m.add_old_start > old_len or m.add_length > old_len - m.add_old_start:
        raise Error(MSG_INVALID_MATCH)
    if m.add_new_start > new_len or m.add_length > new_len - m.add_new_start:
        raise Error(MSG_INVALID_MATCH)
    var copy_start = m.add_new_start + m.add_length
    if copy_start > m.copy_end or m.copy_end > new_len:
        raise Error(MSG_INVALID_MATCH)


def _checked_seek(from_pos: Int, to_pos: Int) -> Int64:
    if to_pos >= from_pos:
        return Int64(to_pos - from_pos)
    return -Int64(from_pos - to_pos)


def _write_payload(mut out: List[UInt8], add: List[UInt8], copy: List[UInt8], seek: Int64):
    """One bidiff control record: add length, add bytes, copy length, copy bytes, seek."""
    _ = encode_u64(UInt64(len(add)), out)
    for b in add:
        out.append(b)
    _ = encode_u64(UInt64(len(copy)), out)
    for b in copy:
        out.append(b)
    _ = encode_i64(seek, out)


def _count_matches_at_offset(
    old: List[UInt8], new: List[UInt8], start: Int, end: Int, offset: Int
) -> Int:
    var new_start = start
    var old_start = start + offset
    if offset < 0:
        var neg = -offset
        new_start = max(start, neg)
        old_start = new_start - neg
    if new_start >= end or old_start >= len(old):
        return 0
    var overlap = min(end - new_start, len(old) - old_start)
    var count = 0
    for i in range(overlap):
        if old[old_start + i] == new[new_start + i]:
            count += 1
    return count


def _matches_at_offset(old: List[UInt8], new: List[UInt8], new_idx: Int, lastoffset: Int) -> Bool:
    var oi = new_idx + lastoffset
    if oi < 0 or oi >= len(old):
        return False
    return old[oi] == new[new_idx]


def _best_extension(
    old: List[UInt8], opos: Int, new: List[UInt8], npos: Int, n: Int, rev: Bool
) -> Int:
    var score = 0
    var best = 0
    var best_len = 0
    for k in range(n):
        var idx = n - 1 - k if rev else k
        score += 1 if old[opos + idx] == new[npos + idx] else -1
        if score > best:
            best = score
            best_len = k + 1
    return best_len


def _best_overlap_split(
    new: List[UInt8], npos: Int, fwd: List[UInt8], fpos: Int, bwd: List[UInt8], bpos: Int, n: Int
) -> Int:
    var score = 0
    var best = 0
    var best_len = 0
    for k in range(n):
        var nb = new[npos + k]
        var delta = (1 if nb == fwd[fpos + k] else 0) - (1 if nb == bwd[bpos + k] else 0)
        score += delta
        if score > best:
            best = score
            best_len = k + 1
    return best_len


def _bsdiff(old: List[UInt8], new: List[UInt8], sa: SuffixArray) -> List[Match]:
    """Port of BsdiffIterator, run to completion."""
    var matches = List[Match]()
    var old_len = len(old)
    var new_len = len(new)
    var scan = 0
    var pos = 0
    var length = 0
    var lastscan = 0
    var lastpos = 0
    var lastoffset = 0
    while scan < new_len:
        var oldscore = 0
        scan += length
        var scsc = scan
        var next_probe = scan
        while scan < new_len:
            if scan >= next_probe:
                var found = sa.longest_match(new, scan)
                pos = found[0]
                length = found[1]
                if scan + length == new_len:
                    next_probe = new_len
                else:
                    next_probe = scan + max(length // 2, 1)
            var match_end = scan + length
            if scsc < match_end:
                oldscore += _count_matches_at_offset(old, new, scsc, match_end, lastoffset)
                scsc = match_end
            var same_length = length == oldscore and length != 0
            var significantly_better = length > oldscore + 8
            if same_length or significantly_better:
                break
            if _matches_at_offset(old, new, scan, lastoffset):
                oldscore -= 1
            scan += 1
            if scan < next_probe:
                pos += 1
                length -= 1
        var done_scanning = scan == new_len
        if length != oldscore or done_scanning:
            var max_fwd = min(scan - lastscan, old_len - lastpos)
            var lenf = _best_extension(old, lastpos, new, lastscan, max_fwd, False)
            var lenb = 0
            if not done_scanning:
                var max_bwd = min(scan - lastscan, pos)
                lenb = _best_extension(old, pos - max_bwd, new, scan - max_bwd, max_bwd, True)
            if lastscan + lenf > scan - lenb:
                var overlap = (lastscan + lenf) - (scan - lenb)
                var bwd_new = scan - lenb
                var fwd_old = lastpos + (lenf - overlap)
                var bwd_old = pos - lenb
                var lens = _best_overlap_split(new, bwd_new, old, fwd_old, old, bwd_old, overlap)
                lenf = lenf - overlap + lens
                lenb -= lens
            matches.append(Match(lastpos, lastscan, lenf, scan - lenb))
            lastscan = scan - lenb
            lastpos = pos - lenb
            lastoffset = pos - scan
    return matches^


def diff_matches(old: List[UInt8], new: List[UInt8], params: DiffParams) raises -> List[Match]:
    var out = List[Match]()
    if len(new) == 0:
        return out^
    if len(old) == 0:
        out.append(Match(0, 0, 0, len(new)))
        return out^
    if _equal(old, new):
        out.append(Match(0, 0, len(new), len(new)))
        return out^
    var sa = SuffixArray(old.copy())
    if params.has_chunk:
        var offset = 0
        var start = 0
        while start < len(new):
            var n = min(params.scan_chunk_size, len(new) - start)
            var chunk = _slice(new, start, n)
            for m in _bsdiff(old, chunk, sa):
                out.append(Match(m.add_old_start, m.add_new_start + offset, m.add_length, m.copy_end + offset))
            offset += n
            start += n
    else:
        for m in _bsdiff(old, new, sa):
            out.append(m)
    return out^


def _equal(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _diff_into_inner(
    old: List[UInt8], new: List[UInt8], params: DiffParams, mut out: List[UInt8]
) raises:
    for b in [UInt8(MAGIC & 0xFF), UInt8((MAGIC >> 8) & 0xFF), UInt8((MAGIC >> 16) & 0xFF), UInt8((MAGIC >> 24) & 0xFF)]:
        out.append(b)
    for b in [UInt8(VERSION & 0xFF), UInt8((VERSION >> 8) & 0xFF), UInt8((VERSION >> 16) & 0xFF), UInt8((VERSION >> 24) & 0xFF)]:
        out.append(b)
    if len(new) == 0:
        return
    if len(old) == 0:
        _write_payload(out, List[UInt8](), new.copy(), 0)
        return
    if _equal(old, new):
        _write_payload(out, _zeros_bytes(len(new)), List[UInt8](), 0)
        return
    var matches = diff_matches(old, new, params)
    # Direct translator: state 0 = initial, 1 = pending match (the Rust Empty state is only
    # entered right before a new pending match is stored, so it needs no separate value).
    var state = 0
    var pm = Match(0, 0, 0, 0)
    for m in matches:
        _validate_match(m, len(old), len(new))
        if state == 0 and m.add_old_start > 0:
            var seek = _checked_seek(0, m.add_old_start)
            _write_payload(out, List[UInt8](), List[UInt8](), seek)
        elif state == 1:
            _emit(out, old, new, pm, True, m)
        pm = m
        state = 1
    if state == 1:
        _emit(out, old, new, pm, False, pm)


def _emit(
    mut out: List[UInt8], old: List[UInt8], new: List[UInt8], pm: Match, has_next: Bool, nm: Match
) raises:
    var seek = Int64(0)
    if has_next:
        seek = _checked_seek(pm.add_old_start + pm.add_length, nm.add_old_start)
    var add = _sub_bytes(new, pm.add_new_start, old, pm.add_old_start, pm.add_length)
    var copy = _slice(new, pm.copy_start(), pm.copy_end - pm.copy_start())
    _write_payload(out, add, copy, seek)


def diff_into_with_params(
    old: List[UInt8], new: List[UInt8], params: DiffParams, mut out: List[UInt8]
) raises:
    var base = len(out)
    try:
        _diff_into_inner(old, new, params, out)
    except err:
        while len(out) > base:
            _ = out.pop()
        raise err^


def diff_into(old: List[UInt8], new: List[UInt8], mut out: List[UInt8]) raises:
    diff_into_with_params(old, new, default_diff_params(), out)


def diff_with_params(old: List[UInt8], new: List[UInt8], params: DiffParams) raises -> List[UInt8]:
    var out = List[UInt8]()
    diff_into_with_params(old, new, params, out)
    return out^


def diff(old: List[UInt8], new: List[UInt8]) raises -> List[UInt8]:
    return diff_with_params(old, new, default_diff_params())
