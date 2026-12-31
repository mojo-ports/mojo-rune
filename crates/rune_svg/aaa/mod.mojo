# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Skia's analytic anti-aliasing scan converter for a path, ported from SkScan_AAAPath.cpp,
SkAnalyticEdge.cpp and SkEdgeBuilder.cpp: the edge walk and the strided fill.

What's left out, as in Rust: the convex walk, inverse fills and the edge clipper. The
scratch-taking fills (fill_bounded_with_scratch, fill_tight_with_scratch) take an AaaFillScratch
placeholder instead of raster.rs's Scratch, which would be an import cycle; they have no buffers
to reuse yet.

Deviations: Rule is two Int constants (RULE_NONZERO, RULE_EVENODD), as in aaa_stub.mojo. Edge
indices use -1 where Rust uses usize::MAX. Scratch buffers are local lists (the Rust
`reuse_edges` and scratch arguments only change allocation, not results). Sorting is a merge sort
on the same total key (upper_y, x, dx, index), so the order equals Rust's unstable sort.
"""

from rune_svg.aaa.blit import AaaMask, blit_trapezoid_row, fixed_to_alpha
from rune_svg.aaa.edge import (
    MAX,
    Edge,
    ACCURACY,
    build_edges_into,
    ceil_to_fixed,
    ceil_to_int,
    floor_to_int,
    sat_add,
)
from rune_svg.path_data import PathBuf
from std.math import ceil, floor

comptime RULE_NONZERO: Int = 0
comptime RULE_EVENODD: Int = 1
comptime ONE: Int = 65536
comptime MAX_AAA_COORD: Float32 = 8191.0
comptime HEAD: Int = 0
comptime TAIL: Int = 1
comptime NONE_IDX: Int = -1


def _w(v: Int) -> Int:
    return ((v + 2147483648) & 4294967295) - 2147483648


def _sat(v: Int) -> Int:
    if v > 2147483647:
        return 2147483647
    if v < -2147483648:
        return -2147483648
    return v


def _snap_alpha(a: Int) -> Int:
    """`RunBasedAdditiveBlitter::snapAlpha`."""
    if a > 247:
        return 255
    if a < 8:
        return 0
    return a


def _has_prev(e: List[Edge], i: Int) -> Bool:
    return e[i].prev != NONE_IDX


def _remove_edge(mut e: List[Edge], i: Int):
    var p = e[i].prev
    var n = e[i].next
    e[p].next = n
    e[n].prev = p


def _insert_edge_after(mut e: List[Edge], i: Int, after: Int):
    var n = e[after].next
    e[i].prev = after
    e[i].next = n
    e[n].prev = i
    e[after].next = i


def _backward_insert_edge_based_on_x(mut e: List[Edge], i: Int):
    var x = e[i].x
    var prev = e[i].prev
    while _has_prev(e, prev) and e[prev].x > x:
        prev = e[prev].prev
    if e[prev].next != i:
        _remove_edge(e, i)
        _insert_edge_after(e, i, prev)


def _backward_insert_start(e: List[Edge], prev_in: Int, x: Int) -> Int:
    var prev = prev_in
    while _has_prev(e, prev) and e[prev].x > x:
        prev = e[prev].prev
    return prev


def _update_next_next_y(y: Int, next_y: Int, mut nn: Int):
    if y > next_y and y < nn:
        nn = y


def _check_intersection(e: List[Edge], i: Int, next_y: Int, mut nn: Int):
    var p = e[i].prev
    if _has_prev(e, p) and _w(e[p].x + e[p].dx) > _w(e[i].x + e[i].dx):
        nn = next_y + (ONE >> ACCURACY)


def _check_intersection_fwd(e: List[Edge], i: Int, next_y: Int, mut nn: Int):
    var n = e[i].next
    if n != NONE_IDX and e[n].next != NONE_IDX and _w(e[i].x + e[i].dx) > _w(e[n].x + e[n].dx):
        nn = next_y + (ONE >> ACCURACY)


def _edges_too_close(e: List[Edge], prev: Int, next: Int, lower_y: Int) -> Bool:
    if next == NONE_IDX or prev == NONE_IDX:
        return False
    var abs_dx = abs(e[next].dx)
    if e[next].dx == -2147483648:
        abs_dx = 2147483647
    var rhs = _sat(e[next].x - abs_dx)
    return e[next].upper_y < lower_y and sat_add(e[prev].x, ONE) >= rhs


def _edges_too_close_rite(prev_rite: Int, ul: Int, ll: Int) -> Bool:
    return prev_rite > floor_to_int(ul) or prev_rite > floor_to_int(ll)


def _insert_new_edges(mut e: List[Edge], new_in: Int, y: Int, mut nn: Int):
    var new = new_in
    if e[new].upper_y > y:
        _update_next_next_y(e[new].upper_y, y, nn)
        return
    var prev = e[new].prev
    if e[prev].x <= e[new].x:
        while e[new].upper_y <= y:
            _check_intersection(e, new, y, nn)
            _update_next_next_y(e[new].lower_y, y, nn)
            new = e[new].next
        _update_next_next_y(e[new].upper_y, y, nn)
        return
    var start = _backward_insert_start(e, prev, e[new].x)
    while True:
        var next = e[new].next
        var placed = False
        while True:
            if e[start].next == new:
                placed = True
                break
            var after = e[start].next
            if e[after].x >= e[new].x:
                break
            start = after
        if not placed:
            _remove_edge(e, new)
            _insert_edge_after(e, new, start)
        _check_intersection(e, new, y, nn)
        _check_intersection_fwd(e, new, y, nn)
        _update_next_next_y(e[new].lower_y, y, nn)
        start = new
        new = next
        if e[new].upper_y > y:
            break
    _update_next_next_y(e[new].upper_y, y, nn)


def _edge_less(e: List[Edge], a: Int, b: Int) -> Bool:
    """(upper_y, x, dx, index) of a < that of b."""
    if e[a].upper_y != e[b].upper_y:
        return e[a].upper_y < e[b].upper_y
    if e[a].x != e[b].x:
        return e[a].x < e[b].x
    if e[a].dx != e[b].dx:
        return e[a].dx < e[b].dx
    return a < b


def _merge_sort(mut v: List[Int], e: List[Edge]):
    var n = len(v)
    if n < 2:
        return
    var width = 1
    var src = v.copy()
    var dst = v.copy()
    while width < n:
        var lo = 0
        while lo < n:
            var mid = min(lo + width, n)
            var hi = min(lo + 2 * width, n)
            var i = lo
            var j = mid
            var k = lo
            while i < mid and j < hi:
                if _edge_less(e, src[j], src[i]):
                    dst[k] = src[j]
                    j += 1
                else:
                    dst[k] = src[i]
                    i += 1
                k += 1
            while i < mid:
                dst[k] = src[i]
                i += 1
                k += 1
            while j < hi:
                dst[k] = src[j]
                j += 1
                k += 1
            lo = hi
        for i in range(n):
            src[i] = dst[i]
        width *= 2
    for i in range(n):
        v[i] = src[i]


def _sort_and_link(mut e: List[Edge]):
    """Sorts the edges after the sentinels and links them between the head (0) and the tail (1)."""
    var order = List[Int]()
    for i in range(2, len(e)):
        order.append(i)
    _merge_sort(order, e)
    var prev = HEAD
    for k in range(len(order)):
        var i = order[k]
        e[prev].next = i
        e[i].prev = prev
        prev = i
    e[prev].next = TAIL
    e[TAIL].prev = prev
    e[HEAD].prev = NONE_IDX
    e[TAIL].next = NONE_IDX


def _walk_edges(
    mut e: List[Edge],
    rule: Int,
    mut mask: AaaMask,
    start_y: Int,
    stop_y: Int,
    left_clip: Int,
    right_clip: Int,
    skip_intersect: Bool,
):
    """`aaa_walk_edges`, for a non-inverse fill into a mask."""
    e[HEAD].x = left_clip
    e[HEAD].upper_x = left_clip
    e[TAIL].x = right_clip
    e[TAIL].upper_x = right_clip
    var y = max(e[e[HEAD].next].upper_y, start_y << 16)
    var nn = MAX
    var i = e[HEAD].next
    while e[i].upper_y <= y:
        e[i].go_y(y)
        _update_next_next_y(e[i].lower_y, y, nn)
        i = e[i].next
    _update_next_next_y(e[i].upper_y, y, nn)
    var winding_mask = -1
    if rule == RULE_EVENODD:
        winding_mask = 1
    # Each row advances y by at least a quarter pixel; this only stops a malformed list.
    for _ in range((stop_y - start_y + 2) * 64):
        var wind = 0
        var in_interval = False
        var prev_x = e[HEAD].x
        var next_y = min(nn, ceil_to_fixed(y + 1))
        var curr = e[HEAD].next
        var left_e = HEAD
        var left = left_clip
        var left_dy = 0
        var prev_rite = floor_to_int(left_clip)
        nn = MAX
        var y_shift = 0
        if ((next_y - y) & (ONE >> 2)) != 0:
            y_shift = 2
            next_y = y + (ONE >> 2)
        elif ((next_y - y) & (ONE >> 1)) != 0:
            y_shift = 1
        var full_alpha = fixed_to_alpha(next_y - y)
        var row = floor_to_int(y)
        while e[curr].upper_y <= y:
            wind = _w(wind + e[curr].winding)
            var prev_in = in_interval
            in_interval = (wind & winding_mask) != 0
            var is_left = in_interval and not prev_in
            var is_rite = (not in_interval) and prev_in
            if is_rite:
                var rite = e[curr].x
                e[curr].go_y_shift(next_y, y_shift)
                var next_left = max(left_clip, e[left_e].x)
                rite = min(right_clip, rite)
                var next_rite = min(right_clip, e[curr].x)
                var close = full_alpha == 0xFF and (
                    _edges_too_close_rite(prev_rite, left, e[left_e].x)
                    or _edges_too_close(e, curr, e[curr].next, next_y)
                )
                blit_trapezoid_row(mask, row, left, rite, next_left, next_rite, left_dy, e[curr].dy, full_alpha, close)
                prev_rite = ceil_to_int(max(rite, e[curr].x))
            else:
                if is_left:
                    left = max(e[curr].x, left_clip)
                    left_dy = e[curr].dy
                    left_e = curr
                e[curr].go_y_shift(next_y, y_shift)
            var next = e[curr].next
            while e[curr].lower_y <= next_y:
                if e[curr].curve_count == 0:
                    break
                e[curr].keep_continuous()
                if not e[curr].update():
                    break
            if e[curr].lower_y <= next_y:
                _remove_edge(e, curr)
            else:
                _update_next_next_y(e[curr].lower_y, next_y, nn)
                var new_x = e[curr].x
                if new_x < prev_x:
                    _backward_insert_edge_based_on_x(e, curr)
                else:
                    prev_x = new_x
                if not skip_intersect:
                    _check_intersection(e, curr, next_y, nn)
            curr = next
        if in_interval:
            var close = full_alpha == 0xFF and _edges_too_close(e, e[left_e].prev, left_e, next_y)
            blit_trapezoid_row(mask, row, left, right_clip, max(left_clip, e[left_e].x), right_clip, left_dy, 0, full_alpha, close)
        y = next_y
        if y >= stop_y << 16:
            break
        _insert_new_edges(e, curr, y, nn)


def fill_bounded(path: PathBuf, rule: Int, w: Int, h: Int, mut out: List[UInt8]) -> Optional[Tuple[Int, Int, Int, Int]]:
    """Covers only the clipped bounding rectangle of `path` inside `out` (w x h, row-major)
    without clearing pixels outside it. Returns the clipped [x0, y0, x1, y1] when a region was
    written, None when nothing was (as Rust's fill_bounded)."""
    if w == 0 or h == 0 or len(out) < w * h:
        return None
    return _fill_clipped(path, rule, w, h, out, False)


struct AaaFillScratch(Movable):
    """Stands in for Rust's AaaFillScratch. The fills here allocate their mask per call, so it
    holds no buffers yet; the scratch-taking fills accept it so the call shape matches Rust."""

    def __init__(out self):
        pass


def fill_bounded_with_scratch(
    path: PathBuf, rule: Int, w: Int, h: Int, mut sc: AaaFillScratch, mut out: List[UInt8]
) -> Optional[Tuple[Int, Int, Int, Int]]:
    """`fill_bounded` with a scratch argument (Rust fill_bounded_with_scratch)."""
    _ = sc
    return fill_bounded(path, rule, w, h, out)


def fill_tight_with_scratch(
    path: PathBuf, rule: Int, w: Int, h: Int, mut sc: AaaFillScratch, mut out: List[UInt8]
) -> Optional[Tuple[Int, Int, Int, Int]]:
    """Writes the clipped rectangle of `path` compactly into `out`, row stride = its width. `out`
    grows to max(len, width * height); bytes past width * height are left alone. Returns the
    clipped [x0, y0, x1, y1], or None (and `out` unchanged) when nothing was written."""
    _ = sc
    if w == 0 or h == 0:
        return None
    return _fill_clipped(path, rule, w, h, out, True)


def _fill_clipped(
    path: PathBuf, rule: Int, w: Int, h: Int, mut out: List[UInt8], tight: Bool
) -> Optional[Tuple[Int, Int, Int, Int]]:
    """Shared body of the bounded fills. `tight` picks the output layout (see fill_tight_with_scratch);
    otherwise the caller has checked that `out` holds w * h bytes."""
    var b = path.bounds
    if not (
        abs(b.left) <= MAX_AAA_COORD
        and abs(b.top) <= MAX_AAA_COORD
        and abs(b.right) <= MAX_AAA_COORD
        and abs(b.bottom) <= MAX_AAA_COORD
    ):
        return None
    for k in range(len(path.points)):
        var p = path.points[k]
        if not (abs(p.x) <= MAX_AAA_COORD and abs(p.y) <= MAX_AAA_COORD):
            return None
    var ir0 = Int(floor(b.left))
    var ir1 = Int(floor(b.top))
    var ir2 = Int(ceil(b.right))
    var ir3 = Int(ceil(b.bottom))
    var clip0 = max(ir0, 0)
    var clip1 = max(ir1, 0)
    var clip2 = min(ir2, w)
    var clip3 = min(ir3, h)
    if clip2 <= clip0 or clip3 <= clip1:
        return None
    var edges = List[Edge]()
    build_edges_into(path, edges)
    if len(edges) <= 2:
        return None
    # Skia's mask blitter takes a region up to 32 wide and 1024 in all; its run blitter the rest.
    var cw = clip2 - clip0
    var ch = clip3 - clip1
    var masked = cw <= 32 and ((cw + 3) & ~3) * ch <= 1024
    var iw = ir2 - ir0
    var ih = ir3 - ir1
    if iw <= 0 or ih <= 0 or iw > 4096 or ih > 4096 or iw * ih > 4096 * 4096:
        return None
    var mask_len = iw * ih + 2
    var mask_data = List[UInt8]()
    for _ in range(mask_len):
        mask_data.append(0)
    var mask = AaaMask(iw, ir0, ir1, mask_data^)
    _sort_and_link(edges)
    var skip_intersect = len(path.points) > ch * 2
    _walk_edges(edges, rule, mask, ir1, ir3, ir0 << 16, ir2 << 16, skip_intersect)
    var src_x = clip0 - ir0
    var src_y0 = clip1 - ir1
    if tight and len(out) < cw * ch:
        out.resize(cw * ch, UInt8(0))
    for row in range(ch):
        var src_start = 1 + (src_y0 + row) * iw + src_x
        var dst_start = row * cw if tight else (clip1 + row) * w + clip0
        for k in range(cw):
            var a = Int(mask.data[src_start + k])
            if masked:
                out[dst_start + k] = UInt8(a)
            else:
                out[dst_start + k] = UInt8(_snap_alpha(a))
    return Optional((clip0, clip1, clip2, clip3))


def fill(path: PathBuf, rule: Int, w: Int, h: Int, mut out: List[UInt8]):
    """Covers `out` (w x h, row-major, cleared first) with `path` in device pixels."""
    for i in range(len(out)):
        out[i] = 0
    _ = fill_bounded(path, rule, w, h, out)
