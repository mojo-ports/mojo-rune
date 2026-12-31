# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/delta/gear.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Content-defined Gear-anchor `>= 1 MiB` identical-span skip for binary delta generation.

Shift-invariant so large unchanged runtime bodies skip suffix sorting even when preceding
headers grow/shrink and trailing signatures change.

Deviations:
- The Rust closure given to `Translator::new` and to `diff` is replaced by owned state: the
  Mojo `Translator` owns its `Writer`, and `diff_matches` returns a List of matches which are
  translated in the same order the Rust callback would receive them.
- The Rust `fast-diff` feature (bidiff crate) is not ported; only the rune_patch path is.
- The Rust `Option<usize>` anchor slot is an `Int` where -1 means `None` (ambiguous anchor).
- `DiffError` is Mojo `raises`.
"""
from rune_patch.diff import DiffParams, Match, diff_matches, diff_with_params
from rune_patch.writer import Translator, Writer

comptime MIN_SKIP_SPAN_BYTES = 1024 * 1024
comptime EXPAND_BLOCK_BYTES = 64 * 1024
comptime GEAR_ANCHOR_MASK: UInt64 = (UInt64(1) << 16) - 1
comptime ANCHOR_FINGERPRINT_LEN = 64
comptime IDENTICAL_MATCH_CHUNK_BYTES = 1024 * 1024
comptime MIN_BIDIFF_SEGMENT_BYTES = 64


@fieldwise_init
struct IdenticalSpan(Copyable, ImplicitlyCopyable):
    var old_start: Int
    var new_start: Int
    var len: Int


def gear_table() -> List[UInt64]:
    """Rust `make_gear_table` (splitmix64-style mixing, computed at run time)."""
    var table = List[UInt64]()
    for _ in range(256):
        table.append(0)
    var state: UInt64 = 0x243F_6A88_85A3_08D3
    for i in range(256):
        state = state + 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB
        table[i] = z ^ (z >> 31)
    return table^


def _fnv1a_64(data: List[UInt8], start: Int, n: Int) -> UInt64:
    var h: UInt64 = 0xCBF2_9CE4_8422_2325
    for i in range(start, start + n):
        h = h ^ UInt64(data[i])
        h = h * 0x0100_0000_01B3
    return h


def _range_eq(a: List[UInt8], a_start: Int, b: List[UInt8], b_start: Int, n: Int) -> Bool:
    for i in range(n):
        if a[a_start + i] != b[b_start + i]:
            return False
    return True


def _expand_backward(
    old: List[UInt8], new: List[UInt8], old_pos: Int, new_pos: Int, new_floor: Int
) -> Tuple[Int, Int]:
    var room = new_pos - new_floor
    if room < 0:
        room = 0
    var max_back = min(old_pos, room)
    var nblocks = max_back // EXPAND_BLOCK_BYTES
    var matched_blocks = 0
    while matched_blocks < nblocks:
        var off = (matched_blocks + 1) * EXPAND_BLOCK_BYTES
        if not _range_eq(old, old_pos - off, new, new_pos - off, EXPAND_BLOCK_BYTES):
            break
        matched_blocks += 1
    var matched = matched_blocks * EXPAND_BLOCK_BYTES
    var rem = max_back - matched
    var tail = 0
    while tail < rem and old[old_pos - matched - 1 - tail] == new[new_pos - matched - 1 - tail]:
        tail += 1
    var total = matched + tail
    return (old_pos - total, new_pos - total)


def _expand_forward(
    old: List[UInt8], new: List[UInt8], old_pos: Int, new_pos: Int
) -> Tuple[Int, Int]:
    var max_fwd = min(len(old) - old_pos, len(new) - new_pos)
    var nblocks = max_fwd // EXPAND_BLOCK_BYTES
    var matched_blocks = 0
    while matched_blocks < nblocks:
        var off = matched_blocks * EXPAND_BLOCK_BYTES
        if not _range_eq(old, old_pos + off, new, new_pos + off, EXPAND_BLOCK_BYTES):
            break
        matched_blocks += 1
    var matched = matched_blocks * EXPAND_BLOCK_BYTES
    var tail = 0
    while matched + tail < max_fwd and old[old_pos + matched + tail] == new[new_pos + matched + tail]:
        tail += 1
    var total = matched + tail
    return (old_pos + total, new_pos + total)


def _select_monotone_spans(candidates: List[IdenticalSpan]) -> List[IdenticalSpan]:
    var n = len(candidates)
    if n <= 1:
        return candidates.copy()
    var best_weight = List[Int]()
    var prev = List[Int]()
    for _ in range(n):
        best_weight.append(0)
        prev.append(-1)
    var best_end = 0
    var best_end_w = 0
    for i in range(n):
        var ci = candidates[i]
        var w = ci.len
        var p = -1
        for j in range(i):
            var cj = candidates[j]
            if cj.old_start + cj.len <= ci.old_start:
                var cand_w = best_weight[j] + ci.len
                if cand_w > w:
                    w = cand_w
                    p = j
        best_weight[i] = w
        prev[i] = p
        if w > best_end_w:
            best_end_w = w
            best_end = i
    var chosen = List[IdenticalSpan]()
    var cur = best_end
    while cur >= 0:
        chosen.append(candidates[cur])
        cur = prev[cur]
    chosen.reverse()
    return chosen^


def find_identical_spans(old: List[UInt8], new: List[UInt8]) -> List[IdenticalSpan]:
    if len(old) < MIN_SKIP_SPAN_BYTES or len(new) < MIN_SKIP_SPAN_BYTES:
        return List[IdenticalSpan]()
    var gear = gear_table()
    var old_anchors = Dict[UInt64, Int]()
    var fp: UInt64 = 0
    var has_last = False
    var last_hash: UInt64 = 0
    for i in range(len(old)):
        fp = (fp << 1) + gear[Int(old[i])]
        if i + 1 >= ANCHOR_FINGERPRINT_LEN and (fp & GEAR_ANCHOR_MASK) == 0:
            var start = i + 1 - ANCHOR_FINGERPRINT_LEN
            var h = _fnv1a_64(old, start, ANCHOR_FINGERPRINT_LEN)
            if has_last and last_hash == h:
                old_anchors[h] = -1
                continue
            has_last = True
            last_hash = h
            if h in old_anchors:
                old_anchors[h] = -1
            else:
                old_anchors[h] = start

    var candidates = List[IdenticalSpan]()
    var new_min = 0
    var j = 0
    var warm_until = ANCHOR_FINGERPRINT_LEN - 1
    fp = 0
    while j < len(new):
        fp = (fp << 1) + gear[Int(new[j])]
        if j >= warm_until and (fp & GEAR_ANCHOR_MASK) == 0:
            var new_anchor = j + 1 - ANCHOR_FINGERPRINT_LEN
            var h = _fnv1a_64(new, new_anchor, ANCHOR_FINGERPRINT_LEN)
            var slot = old_anchors.get(h, -2)
            if slot >= 0:
                var old_anchor = slot
                if _range_eq(old, old_anchor, new, new_anchor, ANCHOR_FINGERPRINT_LEN):
                    var back = _expand_backward(old, new, old_anchor, new_anchor, new_min)
                    var fwd = _expand_forward(
                        old,
                        new,
                        old_anchor + ANCHOR_FINGERPRINT_LEN,
                        new_anchor + ANCHOR_FINGERPRINT_LEN,
                    )
                    var old_start = back[0]
                    var new_start = back[1]
                    var new_end = fwd[1]
                    var length = new_end - new_start
                    if length >= MIN_SKIP_SPAN_BYTES:
                        candidates.append(IdenticalSpan(old_start, new_start, length))
                        new_min = new_end
                    j = new_end
                    fp = 0
                    warm_until = j + ANCHOR_FINGERPRINT_LEN - 1
                    continue
        j += 1
    return _select_monotone_spans(candidates)


def _sub(data: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(data[i])
    return out^


def _ensure_zero_anchor(mut tr: Translator, mut emitted: Bool, first_old_start: Int) raises:
    if not emitted and first_old_start > 0:
        emitted = True
        tr.translate(Match(0, 0, 0, 0))


def _emit_identical_span(
    mut tr: Translator, mut emitted: Bool, old_start: Int, new_start: Int, length: Int
) raises:
    if length == 0:
        return
    _ensure_zero_anchor(tr, emitted, old_start)
    var off = 0
    while off < length:
        var chunk = min(length - off, IDENTICAL_MATCH_CHUNK_BYTES)
        var add_old = old_start + off
        var add_new = new_start + off
        emitted = True
        tr.translate(Match(add_old, add_new, chunk, add_new + chunk))
        off += chunk


def _emit_diff_segment(
    mut tr: Translator,
    mut emitted: Bool,
    old: List[UInt8],
    new: List[UInt8],
    old_lo: Int,
    old_hi: Int,
    new_lo: Int,
    new_hi: Int,
    params: DiffParams,
) raises:
    if new_hi == new_lo:
        return
    _ensure_zero_anchor(tr, emitted, old_lo)
    var old_len = old_hi - old_lo
    var new_len = new_hi - new_lo
    if old_len == 0 or old_len < MIN_BIDIFF_SEGMENT_BYTES or new_len < MIN_BIDIFF_SEGMENT_BYTES:
        var add_length = new_len if old_len == new_len else 0
        emitted = True
        tr.translate(Match(old_lo, new_lo, add_length, new_hi))
        return
    var matches = diff_matches(_sub(old, old_lo, old_hi), _sub(new, new_lo, new_hi), params)
    for m in matches:
        var shifted = Match(
            m.add_old_start + old_lo,
            m.add_new_start + new_lo,
            m.add_length,
            m.copy_end + new_lo,
        )
        emitted = True
        tr.translate(shifted)


def diff_file_bytes(old: List[UInt8], new: List[UInt8], params: DiffParams) raises -> List[UInt8]:
    var spans = find_identical_spans(old, new)
    if len(spans) == 0:
        return diff_with_params(old, new, params)
    var tr = Translator(old.copy(), new.copy(), Writer())
    var emitted = False
    var old_cursor = 0
    var new_cursor = 0
    for k in range(len(spans)):
        var span = spans[k]
        _emit_diff_segment(
            tr, emitted, old, new, old_cursor, span.old_start, new_cursor, span.new_start, params
        )
        _emit_identical_span(tr, emitted, span.old_start, span.new_start, span.len)
        old_cursor = span.old_start + span.len
        new_cursor = span.new_start + span.len
    _emit_diff_segment(
        tr, emitted, old, new, old_cursor, len(old), new_cursor, len(new), params
    )
    return tr^.close()
