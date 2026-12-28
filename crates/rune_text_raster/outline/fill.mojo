# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A whole atlas mask's bytes on the CPU, as the GPU's fill writes them (`fill_mask`).

Deviations (correctness-only rule):
- Lanes: upstream fills eight texels at a time (`F8`) and processes integrals in lane groups.
  Upstream states that every lane is the same arithmetic as one texel alone, so this port runs
  one texel per group. Same bits, slower.
- Scratch buffers (`SCRATCH`, thread-local) are not kept between calls; each call allocates.
- `Census` (diagnostic counters) is not ported; `fill_shared` and `fill_shared_arena` drop the
  census argument.
- The LCD BGR swap (`raster::subpixel::swap_lcd_bgr`) is inlined here.
- `share_rows` sorts its groups with the same keys as upstream; ties cannot occur (indices are
  unique), so any correct sort gives the same order.
"""
from std.math import floor
from std.memory import bitcast
from rune_paint.atlas import Fill, QueuedFill, COVERAGE_LCD_RGB, COVERAGE_LCD_BGR
from rune_text_raster.outline.mod import V2, V4, HINT_REACH
from rune_text_raster.outline.build.mod import SORT_MIN, CONNECTOR
from rune_text_raster.outline.cover import moved, hint_y, HintXf
from rune_text_raster.outline.lanes import lmax, lclamp, y_lanes, integrate_x
from rune_text_raster.outline.store.mod import OutlineStore
from rune_alloc.alloc_sort import f32_sort_key

comptime MARGIN: Float32 = 1.0 / 64.0
comptime STRETCH_EMPTY: Int = 0
comptime STRETCH_WITHIN: Int = 1
comptime STRETCH_BENT: Int = 2
comptime HW: Float32 = 0.5


def _f(bits: UInt32) -> Float32:
    return bitcast[DType.float32](bits)


def _clamp_index(v: Float32, last: Float32) -> Int:
    """`v.clamp(0.0, last) as u32` (NaN as 0)."""
    if not (v > 0.0):
        return 0
    if v >= last:
        return Int(last)
    return Int(v)


@fieldwise_init
struct Piece(Copyable, ImplicitlyCopyable):
    """A piece of one band, moved and hinted once for the whole mask."""
    var band: Int
    var p0: V2
    var p1: V2
    var p2: V2
    var be0: Float32
    var be1: Float32
    var connector: Bool
    var x0: Float32
    var x1: Float32
    var monotone_x: Bool
    var row0: Int
    var row1: Int


@fieldwise_init
struct Cand(Copyable, ImplicitlyCopyable):
    """A piece within one row, before its y lanes."""
    var piece: Int
    var row: Int
    var q0: Float32
    var q1: Float32
    var q2: Float32
    var lo: Float32
    var hi: Float32
    var w0: Float32
    var w1: Float32
    var ty0: Float32
    var ty1: Float32


@fieldwise_init
struct Row(Copyable, ImplicitlyCopyable):
    """A piece within one row: its y lanes, the constant it adds right of a texel, its x extent
    and points, and its stretch between the row's y crossings."""
    var ty0: Float32
    var ty1: Float32
    var right: Float32
    var x0: Float32
    var x1: Float32
    var p0: V2
    var p1: V2
    var p2: V2
    var kind: Int
    var s_lo: Float32
    var s_hi: Float32
    var s_right: Float32


@fieldwise_init
struct Job(Copyable, ImplicitlyCopyable):
    var slot: Int
    var row: Int
    var lx: Float32


struct Scratch(Movable):
    var pieces: List[Piece]
    var band_lo: List[Int]
    var band_hi: List[Int]
    var cands: List[Cand]
    var rows: List[Row]
    var starts: List[Int]
    var by_min: List[Int]
    var tail: List[Float32]
    var ly: List[Float32]

    def __init__(out self):
        self.pieces = List[Piece]()
        self.band_lo = List[Int]()
        self.band_hi = List[Int]()
        self.cands = List[Cand]()
        self.rows = List[Row]()
        self.starts = List[Int]()
        self.by_min = List[Int]()
        self.tail = List[Float32]()
        self.ly = List[Float32]()


def _ly_of(pen_y: Float32, at_y: UInt32, row: Int) -> Float32:
    return pen_y - (Float32(Int(at_y) + row) + 0.5)


def _row_bands(ly: Float32, count: UInt32, scale: Float32, y0: Float32, inv_h: Float32, r: Float32, reach: Float32) -> Tuple[Int, Int]:
    if count > 1:
        var last = Float32(Int(count) - 1)
        var b0 = _clamp_index(floor((((ly - HW) - 2.0 * r - reach) / scale - y0) * inv_h), last)
        var b1 = _clamp_index(floor(((ly + HW + reach) / scale - y0) * inv_h), last)
        return (b0, b1)
    return (0, 0)


def _first_row(near: Float32, mode: Int, y: Float32, h: Int, pen_y: Float32, at_y: UInt32) -> Int:
    """The first row from which the test holds (false, then true down the mask as a row's y
    falls): from an estimate `near`, moved to the exact row."""
    var start = _clamp_index(near, Float32(h))
    var row = start
    while row > 0 and _test(mode, y, _ly_of(pen_y, at_y, row - 1)):
        row -= 1
    while row < h and not _test(mode, y, _ly_of(pen_y, at_y, row)):
        row += 1
    return row


def _test(mode: Int, y: Float32, ly: Float32) -> Bool:
    if mode == 0:
        return y - ly > -0.5
    return y - ly >= 0.5


def _push_band_pieces(
    store: OutlineStore,
    band_head: UInt32,
    band: Int,
    e0: Float32,
    e1: Float32,
    scale: Float32,
    r: Float32,
    at_y: UInt32,
    pen_y: Float32,
    top: Float32,
    h: Int,
    has_hint: Bool,
    hint: HintXf,
    mut pieces: List[Piece],
):
    var entry = store.texel(Int(band_head) + band)
    for k in range(Int(entry[1])):
        var t0 = store.texel(Int(entry[0]) + 2 * k)
        var t1 = store.texel(Int(entry[0]) + 2 * k + 1)
        var code = t1[2]
        var oa = moved(code & 15, r)
        var ob = moved((code >> 4) & 15, r)
        var p0 = V2(_f(t0[0]) * scale + oa[0], _f(t0[1]) * scale + oa[1])
        var p1 = V2(_f(t0[2]) * scale + oa[0], _f(t0[3]) * scale + oa[1])
        var p2 = V2(_f(t1[0]) * scale + ob[0], _f(t1[1]) * scale + ob[1])
        var be0 = e0 + oa[1]
        var be1 = e1 + oa[1]
        if has_hint:
            be0 = hint_y(be0, hint.a, hint.b, hint.c)
            be1 = hint_y(be1, hint.a, hint.b, hint.c)
            p0 = V2(p0[0], hint_y(p0[1], hint.a, hint.b, hint.c))
            p1 = V2(p1[0], hint_y(p1[1], hint.a, hint.b, hint.c))
            p2 = V2(p2[0], hint_y(p2[1], hint.a, hint.b, hint.c))
        var connector = (code & CONNECTOR) != 0
        if connector:
            p1 = V2((p0[0] + p2[0]) * 0.5, (p0[1] + p2[1]) * 0.5)
        var ylo = min(p0[1], p2[1])
        var yhi = max(p0[1], p2[1])
        var y0: Float32
        var y1: Float32
        if connector:
            y0 = ylo
            y1 = yhi
        else:
            y0 = max(ylo, be0)
            y1 = min(yhi, be1)
        var x0 = min(p0[0], p2[0])
        var x1 = max(p0[0], p2[0])
        var row0 = _first_row(top - y1 - HW, 0, y1, h, pen_y, at_y)
        var row1 = _first_row(top - y0 + HW, 1, y0, h, pen_y, at_y)
        pieces.append(Piece(
            band, p0, p1, p2, be0, be1, connector, x0, x1,
            p1[0] >= x0 and p1[0] <= x1, row0, row1,
        ))


def _push_all_bands(
    store: OutlineStore,
    band_head: UInt32,
    count: UInt32,
    y0: Float32,
    inv_h: Float32,
    first: Int,
    last: Int,
    scale: Float32,
    r: Float32,
    at_y: UInt32,
    pen_y: Float32,
    h: Int,
    has_hint: Bool,
    hint: HintXf,
    mut pieces: List[Piece],
):
    var top = pen_y - Float32(at_y) - 0.5
    for band in range(first, last + 1):
        if count > 1:
            var e0 = (y0 + Float32(band) / inv_h) * scale
            var e1 = (y0 + Float32(band + 1) / inv_h) * scale
            _push_band_pieces(store, band_head, band, e0, e1, scale, r, at_y, pen_y, top, h, has_hint, hint, pieces)
        else:
            _push_band_pieces(store, band_head, band, -3.0e38, 3.0e38, scale, r, at_y, pen_y, top, h, has_hint, hint, pieces)


def _rows_in(mut s: Scratch, store: OutlineStore, fill: Fill, at_y: UInt32, h: Int):
    """The rows of a mask `h` texels tall whose top-left texel is at y `at_y` on its page: every
    piece the shader weighs in each row, with its y lanes and constants."""
    var pen_y = _rows_in_prepare(s, store, fill, at_y, h)
    for i in range(len(s.cands)):
        var c = s.cands[i]
        var ty = y_lanes(c.q0, c.q1, c.q2, c.lo, c.hi)
        c.ty0 = ty[0]
        c.ty1 = ty[1]
        s.cands[i] = c
    _rows_in_finish(s, at_y, pen_y, h)


def _rows_in_prepare(mut s: Scratch, store: OutlineStore, fill: Fill, at_y: UInt32, h: Int) -> Float32:
    var scale = fill.scale
    var r = fill.radius
    var pen_y = Float32(at_y) + fill.pen[1]
    var head = store.texel(Int(fill.record))
    var count = head[1]
    var y0 = _f(head[2])
    var inv_h = _f(head[3])
    var has_hint = fill.hint != 0
    var hint = HintXf(V4(0.0), V4(0.0), V4(0.0))
    if has_hint:
        var t0 = store.texel(Int(fill.hint))
        var t1 = store.texel(Int(fill.hint) + 1)
        var t2 = store.texel(Int(fill.hint) + 2)
        hint = HintXf(
            V4(_f(t0[0]), _f(t0[1]), _f(t0[2]), _f(t0[3])),
            V4(_f(t1[0]), _f(t1[1]), _f(t1[2]), _f(t1[3])),
            V4(_f(t2[0]), _f(t2[1]), _f(t2[2]), _f(t2[3])),
        )
    var reach: Float32 = HINT_REACH if has_hint else 0.0
    var first_last = _row_bands(_ly_of(pen_y, at_y, max(h - 1, 0)), count, scale, y0, inv_h, r, reach)
    var top_bands = _row_bands(_ly_of(pen_y, at_y, 0), count, scale, y0, inv_h, r, reach)
    var first = first_last[0]
    var last = top_bands[1]
    s.pieces.clear()
    _push_all_bands(store, head[0], count, y0, inv_h, first, max(last, first), scale, r, at_y, pen_y, h, has_hint, hint, s.pieces)
    s.band_lo.clear()
    s.band_hi.clear()
    for row in range(h):
        var bb = _row_bands(_ly_of(pen_y, at_y, row), count, scale, y0, inv_h, r, reach)
        s.band_lo.append(bb[0])
        s.band_hi.append(bb[1])
    s.cands.clear()
    for i in range(len(s.pieces)):
        var pc = s.pieces[i]
        for row in range(pc.row0, pc.row1):
            if pc.band < s.band_lo[row] or pc.band > s.band_hi[row]:
                continue
            var ly = _ly_of(pen_y, at_y, row)
            var wlo = -HW
            var whi = HW
            if not pc.connector:
                wlo = lmax(wlo, pc.be0 - ly)
                whi = min(whi, pc.be1 - ly)
            var q0 = pc.p0[1] - ly
            var q1 = pc.p1[1] - ly
            var q2 = pc.p2[1] - ly
            var lo = lmax(wlo, min(q0, q2))
            var hi = min(whi, max(q0, q2))
            if hi <= lo:
                continue
            s.cands.append(Cand(i, row, q0, q1, q2, lo, hi, wlo, whi, 0.0, 0.0))
    return pen_y


def _rows_in_finish(mut s: Scratch, at_y: UInt32, pen_y: Float32, h: Int):
    # The row pieces, row by row (a stable count by row keeps record order within each).
    s.starts.clear()
    for _ in range(h + 2):
        s.starts.append(0)
    for c in s.cands:
        s.starts[c.row + 2] += 1
    for k in range(1, len(s.starts) - 1):
        s.starts[k + 1] += s.starts[k]
    s.rows.clear()
    for _ in range(len(s.cands)):
        s.rows.append(Row(0.0, 0.0, 0.0, 0.0, 0.0, V2(0.0), V2(0.0), V2(0.0), STRETCH_EMPTY, 0.0, 0.0, 0.0))
    for c in s.cands:
        var pc = s.pieces[c.piece]
        var q1y = c.q0
        var q2y = c.q1
        var q3y = c.q2
        var ty0 = c.ty0
        var ty1 = c.ty1
        var right = 2.0 * HW * (lclamp(q3y, c.w0, c.w1) - lclamp(q1y, c.w0, c.w1))
        var kind: Int
        var s_lo: Float32 = 0.0
        var s_hi: Float32 = 0.0
        var s_right: Float32 = 0.0
        if ty1 <= ty0:
            kind = STRETCH_EMPTY
        elif not pc.monotone_x:
            kind = STRETCH_BENT
        else:
            # The integral right of a texel: both x lanes clamp to the same end of `ty`, which
            # leaves the last term of `outline_integrate` over the whole of `ty`.
            var a2y = q1y - 2.0 * q2y + q3y
            var a1y = 2.0 * (q2y - q1y)
            var d = max(ty1 - ty0, 0.0)
            var tm = 0.5 * (ty0 + ty1)
            s_right = d * (2.0 * a2y * tm + a1y) * (2.0 * HW)
            var a2x = pc.p0[0] - 2.0 * pc.p1[0] + pc.p2[0]
            var a1x = 2.0 * (pc.p1[0] - pc.p0[0])
            var xa = (a2x * ty0 + a1x) * ty0 + pc.p0[0]
            var xb = (a2x * ty1 + a1x) * ty1 + pc.p0[0]
            kind = STRETCH_WITHIN
            s_lo = min(xa, xb) - MARGIN
            s_hi = max(xa, xb) + MARGIN
        var slot = s.starts[c.row + 1]
        s.rows[slot] = Row(ty0, ty1, right, pc.x0, pc.x1, pc.p0, pc.p1, pc.p2, kind, s_lo, s_hi, s_right)
        s.starts[c.row + 1] = slot + 1
    # Each row's pieces by their left edge (stable: equal edges keep record order), and the row's
    # tails: `tail[k]` sums the constants of the pieces from `k` on in that order.
    s.by_min.clear()
    s.tail.clear()
    for row in range(h):
        var a = s.starts[row]
        var b = s.starts[row + 1]
        var n = b - a
        var local: List[Int] = []
        for i in range(n):
            local.append(i)
        # Stable insertion sort by the left edge's sort key.
        for i in range(1, n):
            var item = local[i]
            var key = f32_sort_key(s.rows[a + item].x0)
            var j = i
            while j > 0 and f32_sort_key(s.rows[a + local[j - 1]].x0) > key:
                local[j] = local[j - 1]
                j -= 1
            local[j] = item
        for i in range(n):
            s.by_min.append(local[i])
        var base = len(s.tail)
        for _ in range(n + 1):
            s.tail.append(0.0)
        for k in range(n - 1, -1, -1):
            s.tail[base + k] = s.tail[base + k + 1] + s.rows[a + local[k]].right
    s.ly.clear()
    for row in range(h):
        s.ly.append(_ly_of(pen_y, at_y, row))


def _byte(acc: Float32) -> UInt8:
    """A texel's level: its coverage rounded to the R8 target's, ties to even (the 2^23 trick)."""
    comptime SHIFT: Float32 = 8388608.0
    var v = min(abs(acc) / (4.0 * HW * HW), 1.0)
    var q = (v * 255.0 + SHIFT) - SHIFT
    if not (q >= 0.0):
        return 0
    return UInt8(Int(q))


def _texels_in_lanes(
    mut s: Scratch,
    at_x: UInt32,
    pen_x: Float32,
    w: Int,
    h: Int,
    subpixel: Bool,
    mut out: List[UInt8],
):
    var pen = Float32(at_x) + pen_x

    for row in range(h):
        var a = s.starts[row]
        var b = s.starts[row + 1]
        var base = len(out)
        for _ in range(w):
            out.append(0)
        if b == a:
            continue
        var ly = s.ly[row]
        for col in range(w):
            var lx_raw = Float32(Int(at_x) + col) + 0.5 - pen
            var lx = lx_raw / 3.0 if subpixel else lx_raw
            # Pieces in left-edge order: how many have started to span the texel.
            var started = 0
            var slots: List[Float32] = []
            var jobs: List[Job] = []
            for idx in range(a, b):
                var i = s.by_min[idx]
                var rp = s.rows[a + i]
                if rp.x0 - lx >= HW:
                    break
                if rp.x1 - lx <= -HW:
                    if rp.x0 - lx < HW:
                        started += 1
                    continue
                var begun = (rp.x0 - lx) < HW
                if begun:
                    started += 1
                var spans = begun and ((rp.x1 - lx) > -HW)
                if not spans:
                    continue
                var constant: Float32 = 0.0
                var integral: Bool
                if rp.kind == STRETCH_EMPTY:
                    continue
                elif rp.kind == STRETCH_WITHIN:
                    var right_of = (rp.s_lo - lx) >= HW
                    var left_of = (rp.s_hi - lx) <= -HW
                    if spans and right_of:
                        constant = rp.s_right
                    integral = spans and not right_of and not left_of
                else:
                    integral = spans
                var slot = len(slots)
                slots.append(constant)
                if integral:
                    jobs.append(Job(slot, a + i, lx))
            # The integrals of this texel's pieces, then the sum.
            for jb in jobs:
                var rp = s.rows[jb.row]
                var q1 = V2(rp.p0[0] - jb.lx, rp.p0[1] - ly)
                var q2 = V2(rp.p1[0] - jb.lx, rp.p1[1] - ly)
                var q3 = V2(rp.p2[0] - jb.lx, rp.p2[1] - ly)
                var cov = integrate_x(q1, q2, q3, V2(rp.ty0, rp.ty1), HW)
                slots[jb.slot] = cov
            var tv = s.tail[a + row + started]
            var acc: Float32 = 0.0 if tv == 0.0 else tv
            for v in slots:
                acc = acc + v
            out[base + col] = _byte(acc)


def fill_mask(store: OutlineStore, fill: Fill, at: SIMD[DType.uint32, 2], w: Int, h: Int, mut out: List[UInt8]):
    """The bytes the GPU's atlas fill writes for a `w` x `h` mask whose top-left texel is `at` on
    its page, appended to `out` row by row."""
    var s = Scratch()
    _rows_in(s, store, fill, at[1], h)
    _texels_in(s, fill.coverage, fill.pen[0], at[0], w, h, out)


def _texels_in(
    mut s: Scratch,
    coverage: UInt32,
    pen_x: Float32,
    at_x: UInt32,
    w: Int,
    h: Int,
    mut out: List[UInt8],
):
    var is_bgr = coverage == COVERAGE_LCD_BGR
    var subpixel = is_bgr or coverage == COVERAGE_LCD_RGB
    var start = len(out)
    _texels_in_lanes(s, at_x, pen_x, w, h, subpixel, out)
    if is_bgr:
        var i = start
        while i + 3 <= len(out):
            var t = out[i]
            out[i] = out[i + 2]
            out[i + 2] = t
            i += 3


def _fill_shared_one(
    mut s: Scratch,
    store: OutlineStore,
    q: QueuedFill,
    mut rows_ready: Bool,
    mut out: List[UInt8],
):
    """One queued fill of a shared group: rows once per group (re-taken when the pen y differs),
    then its texels."""
    var x = Int(q.rect[0])
    var y = q.rect[1]
    var w = Int(q.rect[2])
    var h = Int(q.rect[3])
    var pen_y = Float32(y) + q.fill.pen[1]
    var same = rows_ready
    if same:
        for row in range(h):
            if pen_y - (Float32(Int(y) + row) + 0.5) != s.ly[row]:
                same = False
                break
    if not same:
        _rows_in(s, store, q.fill, y, h)
        rows_ready = True
    _texels_in(s, q.fill.coverage, q.fill.pen[0], UInt32(x), w, h, out)


def share_rows(fills: List[QueuedFill]) -> List[List[Int]]:
    """Groups of `fills` whose masks share their rows (record, hint, scale, radius, coverage
    function, height, pen y), in first-seen group order, with ascending indices in each group."""
    var entries: List[Tuple[List[UInt32], Int]] = []
    for i in range(len(fills)):
        var f = fills[i].fill
        var key: List[UInt32] = [
            f.record, f.hint, bitcast[DType.uint32](f.scale), bitcast[DType.uint32](f.radius),
            f.coverage, fills[i].rect[3], bitcast[DType.uint32](f.pen[1]),
        ]
        entries.append((key^, i))
    # Insertion sort of (key, index) pairs: the order is total since the indices are distinct.
    for i in range(1, len(entries)):
        var item = entries[i].copy()
        var j = i
        while j > 0 and _entry_less(item, entries[j - 1]):
            entries[j] = entries[j - 1].copy()
            j -= 1
        entries[j] = item^
    var groups: List[List[Int]] = []
    if len(entries) == 0:
        return groups^
    var prev = entries[0][0].copy()
    groups.append(List[Int]())
    for e in entries:
        if not _key_eq(e[0], prev):
            groups.append(List[Int]())
            prev = e[0].copy()
        groups[len(groups) - 1].append(e[1])
    # Order the groups by their first (smallest) index.
    for i in range(1, len(groups)):
        var item = groups[i].copy()
        var j = i
        while j > 0 and item[0] < groups[j - 1][0]:
            groups[j] = groups[j - 1].copy()
            j -= 1
        groups[j] = item^
    return groups^


def _key_eq(a: List[UInt32], b: List[UInt32]) -> Bool:
    for k in range(len(a)):
        if a[k] != b[k]:
            return False
    return True


def _entry_less(a: Tuple[List[UInt32], Int], b: Tuple[List[UInt32], Int]) -> Bool:
    for k in range(len(a[0])):
        if a[0][k] != b[0][k]:
            return a[0][k] < b[0][k]
    return a[1] < b[1]


def fill_shared(store: OutlineStore, fills: List[QueuedFill], group: List[Int], mut outs: List[List[UInt8]]):
    """Fills one group of `share_rows` (`group` indexes `fills`), each mask into its `outs` entry
    (cleared first): the rows once, then each mask's texels."""
    var s = Scratch()
    var rows_ready = False
    for k in range(min(len(group), len(outs))):
        outs[k] = List[UInt8]()
        _fill_shared_one(s, store, fills[group[k]], rows_ready, outs[k])


def fill_shared_arena(
    store: OutlineStore,
    fills: List[QueuedFill],
    group: List[Int],
    mut bytes: List[UInt8],
    mut offsets: List[Int],
):
    """Fills one group contiguously into `bytes` (appending) and sets `offsets` to
    `group.len() + 1` byte bounds: mask `k` is `bytes[offsets[k]:offsets[k + 1]]`."""
    offsets = List[Int]()
    offsets.append(len(bytes))
    if len(group) == 0:
        return
    var s = Scratch()
    var rows_ready = False
    for i in group:
        _fill_shared_one(s, store, fills[i], rows_ready, bytes)
        offsets.append(len(bytes))
