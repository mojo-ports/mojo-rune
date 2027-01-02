# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/overlap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Conservative contour cleanup for non-zero-winding macOS rasterization."""

from std.math import atan2, inf, sqrt
from rune_text_raster.raster.macos.flatten import flatten_into
from rune_text_raster.raster.macos.mod import Cmd
from rune_text_raster.raster.macos.overlap_touch import (
    row_shared_len,
    shares_level_edge,
)


def _include(
    bounds: Tuple[Float64, Float64, Float64, Float64],
    point: Tuple[Float64, Float64],
) -> Tuple[Float64, Float64, Float64, Float64]:
    return (
        min(bounds[0], point[0]),
        min(bounds[1], point[1]),
        max(bounds[2], point[0]),
        max(bounds[3], point[1]),
    )


def _degenerate(bounds: Tuple[Float64, Float64, Float64, Float64]) -> Bool:
    return bounds[2] - bounds[0] <= 1e-5 or bounds[3] - bounds[1] <= 1e-6


def _drop_degenerate_contours(mut path_a: List[Cmd], mut path_b: List[Cmd]):
    path_b.clear()
    var i = 0
    while i < len(path_a):
        var start = i
        var bounds = (
            inf[DType.float64](),
            inf[DType.float64](),
            -inf[DType.float64](),
            -inf[DType.float64](),
        )
        var end = i
        while end < len(path_a):
            match path_a[end]:
                case Cmd.Move(point):
                    if end > start:
                        break
                    bounds = _include(bounds, point)
                case Cmd.Line(point):
                    bounds = _include(bounds, point)
                case Cmd.Quad(control, point):
                    bounds = _include(bounds, control)
                    bounds = _include(bounds, point)
                case Cmd.Cubic(a, b, point):
                    bounds = _include(bounds, a)
                    bounds = _include(bounds, b)
                    bounds = _include(bounds, point)
                case Cmd.Close():
                    end += 1
                    break
            end += 1
        if not _degenerate(bounds):
            for j in range(start, end):
                path_b.append(path_a[j])
        i = max(end, start + 1)
    path_a.clear()
    for cmd in path_b:
        path_a.append(cmd)
    path_b.clear()


def _resolve_into(
    mut path_a: List[Cmd], mut path_b: List[Cmd], unite: Bool
) -> Bool:
    if len(path_a) == 0:
        return True
    if not unite:
        _drop_degenerate_contours(path_a, path_b)
        return not _needs_union(path_a, True)
    if not _needs_union(path_a, False):
        return True
    path_b.clear()
    if not _build_union(path_a, path_b):
        return False
    path_a.clear()
    for cmd in path_b:
        path_a.append(cmd)
    path_b.clear()
    return True


def cell_acc_safe(path: List[Cmd]) -> Bool:
    return not _needs_union(path, False)


def _push_scan_seg(
    mut segs: List[Tuple[Float64, Float64, Float64, Float64, Int32, Int32]],
    a: Tuple[Float64, Float64],
    b: Tuple[Float64, Float64],
    contour: Int32,
):
    if a[1] < b[1]:
        segs.append((a[0], a[1], b[0], b[1], Int32(1), contour))
    elif b[1] < a[1]:
        segs.append((b[0], b[1], a[0], a[1], Int32(-1), contour))


def _x_at(
    seg: Tuple[Float64, Float64, Float64, Float64, Int32, Int32], y: Float64
) -> Float64:
    var t = (y - seg[1]) / (seg[3] - seg[1])
    return (seg[2] - seg[0]) * t + seg[0]


def _needs_union(path: List[Cmd], include_touch: Bool) -> Bool:
    if len(path) == 0:
        return False
    var flat = List[Cmd]()
    flatten_into(path, flat)
    var segs = List[Tuple[Float64, Float64, Float64, Float64, Int32, Int32]]()
    var ys = List[Float64]()
    var first = (0.0, 0.0)
    var current = first
    var open = False
    var contour = Int32(0)
    for cmd in flat:
        match cmd:
            case Cmd.Move(point):
                if open:
                    _push_scan_seg(segs, current, first, contour)
                contour += 1
                first = point
                current = point
                open = True
            case Cmd.Line(point):
                if open:
                    _push_scan_seg(segs, current, point, contour)
                    current = point
            case Cmd.Close():
                if open:
                    _push_scan_seg(segs, current, first, contour)
                    current = first
                    open = False
            case _:
                pass
    if open:
        _push_scan_seg(segs, current, first, contour)
    if len(segs) == 0:
        return False

    for seg in segs:
        ys.append(seg[1])
        ys.append(seg[3])
    for i in range(len(segs)):
        var a = segs[i]
        for j in range(i + 1, len(segs)):
            var b = segs[j]
            var y0 = max(a[1], b[1])
            var y1 = min(a[3], b[3])
            if y1 - y0 <= 1e-6:
                continue
            var d0 = _x_at(a, y0) - _x_at(b, y0)
            var d1 = _x_at(a, y1) - _x_at(b, y1)
            if (d0 < -1e-5 and d1 > 1e-5) or (d0 > 1e-5 and d1 < -1e-5):
                var yc = y0 + (y1 - y0) * d0 / (d0 - d1)
                if yc > y0 + 1e-6 and yc < y1 - 1e-6:
                    ys.append(yc)

    for i in range(1, len(ys)):
        var item = ys[i]
        var j = i
        while j > 0 and ys[j - 1] > item:
            ys[j] = ys[j - 1]
            j -= 1
        ys[j] = item
    var unique = List[Float64]()
    for y in ys:
        if len(unique) == 0 or y - unique[len(unique) - 1] > 1e-6:
            unique.append(y)

    var positive = False
    var negative = False
    var multi = False
    var shared = 0.0
    var row = List[Tuple[Float64, Float64, Float64, Int32, Int32]]()
    for slab in range(len(unique) - 1):
        var y0 = unique[slab]
        var y1 = unique[slab + 1]
        if y1 - y0 <= 1e-6:
            continue
        var ym = (y0 + y1) * 0.5
        row.clear()
        for seg in segs:
            if seg[1] <= ym and seg[3] > ym:
                row.append(
                    (
                        _x_at(seg, ym),
                        _x_at(seg, y0),
                        _x_at(seg, y1),
                        seg[4],
                        seg[5],
                    )
                )
        for i in range(1, len(row)):
            var item = row[i]
            var j = i
            while j > 0 and row[j - 1][0] > item[0]:
                row[j] = row[j - 1]
                j -= 1
            row[j] = item
        shared += row_shared_len(row, y1 - y0)
        var winding = Int32(0)
        var idx = 0
        while idx < len(row):
            var gx = row[idx][0]
            var sum = Int32(0)
            var gx_end = gx
            while idx < len(row) and row[idx][0] - gx <= 1e-5:
                sum += row[idx][3]
                gx_end = row[idx][0]
                idx += 1
            winding += sum
            if idx < len(row) and row[idx][0] - gx_end > 1e-4:
                positive = positive or winding > 0
                negative = negative or winding < 0
                multi = multi or abs(winding) > 1
                if (positive and negative) or multi:
                    return True
    if include_touch and (shared >= 0.25 or shares_level_edge(flat)):
        return True
    return False


def _build_union(path: List[Cmd], mut out: List[Cmd]) -> Bool:
    var flat = List[Cmd]()
    flatten_into(path, flat)
    var segs = List[Tuple[Float64, Float64, Float64, Float64, Int32, Int32]]()
    var ys = List[Float64]()
    var first = (0.0, 0.0)
    var current = first
    var open = False
    var contour = Int32(0)
    for cmd in flat:
        match cmd:
            case Cmd.Move(point):
                if open:
                    _push_scan_seg(segs, current, first, contour)
                contour += 1
                first = point
                current = point
                open = True
            case Cmd.Line(point):
                if open:
                    _push_scan_seg(segs, current, point, contour)
                    current = point
            case Cmd.Close():
                if open:
                    _push_scan_seg(segs, current, first, contour)
                    current = first
                    open = False
            case _:
                pass
    if open:
        _push_scan_seg(segs, current, first, contour)
    if len(segs) == 0:
        out.clear()
        return True
    if len(segs) > 4096:
        return False

    for seg in segs:
        ys.append(seg[1])
        ys.append(seg[3])
    for i in range(len(segs)):
        var a = segs[i]
        for j in range(i + 1, len(segs)):
            var b = segs[j]
            var y0 = max(a[1], b[1])
            var y1 = min(a[3], b[3])
            if y1 - y0 <= 1e-6:
                continue
            var d0 = _x_at(a, y0) - _x_at(b, y0)
            var d1 = _x_at(a, y1) - _x_at(b, y1)
            if (d0 < -1e-5 and d1 > 1e-5) or (d0 > 1e-5 and d1 < -1e-5):
                var yc = y0 + (y1 - y0) * d0 / (d0 - d1)
                if yc > y0 + 1e-6 and yc < y1 - 1e-6:
                    ys.append(yc)
    if len(ys) > 16384:
        return False
    for i in range(1, len(ys)):
        var item = ys[i]
        var j = i
        while j > 0 and ys[j - 1] > item:
            ys[j] = ys[j - 1]
            j -= 1
        ys[j] = item
    var unique = List[Float64]()
    for y in ys:
        if len(unique) == 0 or y - unique[len(unique) - 1] > 1e-6:
            unique.append(y)
    if len(unique) < 2:
        out.clear()
        return True

    out.clear()
    var row = List[Tuple[Float64, Float64, Float64, Int32]]()
    var traps = List[Tuple[Float64, Float64, Float64, Float64]]()
    var slab_starts = List[Int]()
    slab_starts.append(0)
    for slab in range(len(unique) - 1):
        var y0 = unique[slab]
        var y1 = unique[slab + 1]
        if y1 - y0 <= 1e-6:
            slab_starts.append(len(traps))
            continue
        var ym = (y0 + y1) * 0.5
        row.clear()
        for seg in segs:
            if seg[1] <= ym and seg[3] > ym:
                row.append(
                    (_x_at(seg, ym), _x_at(seg, y0), _x_at(seg, y1), seg[4])
                )
        for i in range(1, len(row)):
            var item = row[i]
            var j = i
            while j > 0 and row[j - 1][0] > item[0]:
                row[j] = row[j - 1]
                j -= 1
            row[j] = item

        var slab_traps = List[Tuple[Float64, Float64, Float64, Float64]]()
        var winding = Int32(0)
        var has_left = False
        var left0 = 0.0
        var left1 = 0.0
        var idx = 0
        while idx < len(row):
            var gx = row[idx][0]
            var min0 = row[idx][1]
            var max0 = min0
            var min1 = row[idx][2]
            var max1 = min1
            var delta = Int32(0)
            while idx < len(row) and row[idx][0] - gx <= 1e-5:
                min0 = min(min0, row[idx][1])
                max0 = max(max0, row[idx][1])
                min1 = min(min1, row[idx][2])
                max1 = max(max1, row[idx][2])
                delta += row[idx][3]
                idx += 1
            var previous_winding = winding
            winding += delta
            if previous_winding == 0 and winding != 0:
                left0 = min0
                left1 = min1
                has_left = True
            elif previous_winding != 0 and winding == 0 and has_left:
                slab_traps.append((left0, max0, left1, max1))
                has_left = False

        var prev0 = -inf[DType.float64]()
        var prev1 = -inf[DType.float64]()
        for trap in slab_traps:
            var lx0 = max(trap[0], prev0)
            var rx0 = max(trap[1], lx0)
            var lx1 = max(trap[2], prev1)
            var rx1 = max(trap[3], lx1)
            prev0 = rx0
            prev1 = rx1
            if (rx0 - lx0) + (rx1 - lx1) <= 1e-6:
                continue
            traps.append((lx0, rx0, lx1, rx1))
        slab_starts.append(len(traps))
    return _chain_union(traps, unique, slab_starts, out)


def _cluster_of(clusters: List[Float64], x: Float64) -> Int:
    var result = Int(0)
    for i in range(len(clusters)):
        if clusters[i] <= x:
            result = i
        else:
            break
    return result


def _chain_union(
    traps: List[Tuple[Float64, Float64, Float64, Float64]],
    ys: List[Float64],
    slab_starts: List[Int],
    mut out: List[Cmd],
) -> Bool:
    var verts = List[Tuple[Float64, Float64]]()
    var edges = List[Tuple[Int32, Int32]]()
    var xs = List[Float64]()
    var clusters = List[Float64]()
    var delta = List[Int32]()
    var prev_bot_ids = List[Tuple[Int32, Int32]]()
    var cur_bot_ids = List[Tuple[Int32, Int32]]()
    var num_slabs = len(ys) - 1
    for k in range(len(ys)):
        var below_lo = slab_starts[k - 1] if k > 0 else 0
        var below_hi = slab_starts[k] if k > 0 else 0
        var above_lo = slab_starts[k]
        var above_hi = slab_starts[k + 1] if k < num_slabs else above_lo
        if below_lo == below_hi and above_lo == above_hi:
            prev_bot_ids.clear()
            continue
        xs.clear()
        for i in range(below_lo, below_hi):
            xs.append(traps[i][2])
            xs.append(traps[i][3])
        for i in range(above_lo, above_hi):
            xs.append(traps[i][0])
            xs.append(traps[i][1])
        for i in range(1, len(xs)):
            var item = xs[i]
            var j = i
            while j > 0 and xs[j - 1] > item:
                xs[j] = xs[j - 1]
                j -= 1
            xs[j] = item
        clusters.clear()
        for x in xs:
            if len(clusters) == 0 or x - clusters[len(clusters) - 1] > 1e-5:
                clusters.append(x)

        var base_v = len(verts)
        for x in clusters:
            verts.append((x, ys[k]))
        delta.clear()
        for _ in range(len(clusters)):
            delta.append(0)
        for i in range(below_lo, below_hi):
            var trap = traps[i]
            var tl = _cluster_of(clusters, trap[2])
            var tr = _cluster_of(clusters, trap[3])
            var below_ids = prev_bot_ids[i - below_lo]
            edges.append((Int32(base_v + tl), below_ids[0]))
            edges.append((below_ids[1], Int32(base_v + tr)))
            if tl < tr:
                delta[tl] -= 1
                delta[tr] += 1

        cur_bot_ids.clear()
        for i in range(above_lo, above_hi):
            var trap = traps[i]
            var bl = _cluster_of(clusters, trap[0])
            var br = _cluster_of(clusters, trap[1])
            cur_bot_ids.append((Int32(base_v + bl), Int32(base_v + br)))
            if bl < br:
                delta[bl] += 1
                delta[br] -= 1

        var h = Int32(0)
        for i in range(len(clusters) - 1):
            h += delta[i]
            var a = Int32(base_v + i)
            var b = a + 1
            if h > 0:
                for _ in range(Int(h)):
                    edges.append((a, b))
            elif h < 0:
                for _ in range(Int(-h)):
                    edges.append((b, a))
        var previous_ids = prev_bot_ids.copy()
        prev_bot_ids.clear()
        for ids in cur_bot_ids:
            prev_bot_ids.append(ids)
        cur_bot_ids.clear()
        for ids in previous_ids:
            cur_bot_ids.append(ids)
    return _chain_loops(verts, edges, out)


def _collinear_mid(
    a: Tuple[Float64, Float64],
    b: Tuple[Float64, Float64],
    c: Tuple[Float64, Float64],
) -> Bool:
    var abx = b[0] - a[0]
    var aby = b[1] - a[1]
    var bcx = c[0] - b[0]
    var bcy = c[1] - b[1]
    if abx * bcx + aby * bcy < 0.0:
        return False
    var acx = c[0] - a[0]
    var acy = c[1] - a[1]
    var length = sqrt(acx * acx + acy * acy)
    var cross = abs(abx * acy - aby * acx)
    return cross <= 1e-6 * length


def _emit_ring(ring: List[Tuple[Float64, Float64]], mut out: List[Cmd]):
    var slim = List[Tuple[Float64, Float64]]()
    for point in ring:
        if len(slim) > 0:
            var last = slim[len(slim) - 1]
            if last[0] == point[0] and last[1] == point[1]:
                continue
        while len(slim) >= 2 and _collinear_mid(
            slim[len(slim) - 2], slim[len(slim) - 1], point
        ):
            _ = slim.pop()
        slim.append(point)
    while len(slim) >= 3 and _collinear_mid(
        slim[len(slim) - 2], slim[len(slim) - 1], slim[0]
    ):
        _ = slim.pop()
    while len(slim) >= 3 and _collinear_mid(
        slim[len(slim) - 1], slim[0], slim[1]
    ):
        var shifted = List[Tuple[Float64, Float64]]()
        for i in range(1, len(slim)):
            shifted.append(slim[i])
        slim = shifted^
    if len(slim) < 3:
        return
    out.append(Cmd.Move(slim[0]))
    for i in range(1, len(slim)):
        out.append(Cmd.Line(slim[i]))
    out.append(Cmd.Close())


def _chain_loops(
    verts: List[Tuple[Float64, Float64]],
    edges: List[Tuple[Int32, Int32]],
    mut out: List[Cmd],
) -> Bool:
    if len(edges) == 0:
        return True
    var head = List[Int32]()
    var next = List[Int32]()
    var used = List[Bool]()
    for _ in range(len(verts)):
        head.append(Int32(-1))
    for _ in range(len(edges)):
        next.append(Int32(-1))
        used.append(False)
    for i in range(len(edges)):
        var src = Int(edges[i][0])
        next[i] = head[src]
        head[src] = Int32(i)

    var ring = List[Tuple[Float64, Float64]]()
    for e0 in range(len(edges)):
        if used[e0]:
            continue
        used[e0] = True
        var start = edges[e0][0]
        var current = edges[e0][1]
        var previous = start
        ring.clear()
        ring.append(verts[Int(start)])
        while current != start:
            var p_cur = verts[Int(current)]
            var p_prev = verts[Int(previous)]
            ring.append(p_cur)
            var in_x = p_cur[0] - p_prev[0]
            var in_y = p_cur[1] - p_prev[1]
            var best = Int32(-1)
            var best_angle = -inf[DType.float64]()
            var edge_index = head[Int(current)]
            while edge_index != -1:
                var idx = Int(edge_index)
                if not used[idx]:
                    var p_to = verts[Int(edges[idx][1])]
                    var out_x = p_to[0] - p_cur[0]
                    var out_y = p_to[1] - p_cur[1]
                    var cross = in_x * out_y - in_y * out_x
                    var dot = in_x * out_x + in_y * out_y
                    var angle = atan2(cross, dot)
                    if best == -1 or angle > best_angle:
                        best = edge_index
                        best_angle = angle
                edge_index = next[idx]
            if best == -1:
                return False
            used[Int(best)] = True
            previous = current
            current = edges[Int(best)][1]
        _emit_ring(ring, out)
    return True


def _signed_area(path: List[Cmd]) -> Float64:
    var area = 0.0
    var first = (0.0, 0.0)
    var previous = first
    for cmd in path:
        match cmd:
            case Cmd.Move(point):
                first = point
                previous = point
            case Cmd.Line(point):
                area += previous[0] * point[1] - point[0] * previous[1]
                previous = point
            case Cmd.Quad(_, point):
                area += previous[0] * point[1] - point[0] * previous[1]
                previous = point
            case Cmd.Cubic(_, _, point):
                area += previous[0] * point[1] - point[0] * previous[1]
                previous = point
            case Cmd.Close():
                area += previous[0] * first[1] - first[0] * previous[1]
                previous = first
    return area


def _flush_reversed(
    mut segs: List[Tuple[Tuple[Float64, Float64], Cmd]],
    mut out: List[Cmd],
    current: Tuple[Float64, Float64],
):
    if len(segs) == 0:
        return
    out.append(Cmd.Move(current))
    for j in range(len(segs)):
        var entry = segs[len(segs) - j - 1]
        match entry[1]:
            case Cmd.Quad(control, _):
                out.append(Cmd.Quad(control, entry[0]))
            case Cmd.Cubic(a, b, _):
                out.append(Cmd.Cubic(b, a, entry[0]))
            case _:
                out.append(Cmd.Line(entry[0]))
    out.append(Cmd.Close())
    segs.clear()


def _normalize_into(
    mut path_a: List[Cmd],
    mut path_b: List[Cmd],
    mut segs: List[Tuple[Tuple[Float64, Float64], Cmd]],
):
    flatten_into(path_a, path_b)
    var area = _signed_area(path_b)
    path_b.clear()
    if area >= 0.0:
        return
    segs.clear()
    var first = (0.0, 0.0)
    var current = first
    var open = False
    for cmd in path_a:
        match cmd:
            case Cmd.Move(point):
                if open:
                    _flush_reversed(segs, path_b, current)
                first = point
                current = point
                open = True
            case Cmd.Close():
                if open:
                    _flush_reversed(segs, path_b, current)
                    current = first
                    open = False
            case Cmd.Line(point):
                segs.append((current, cmd))
                current = point
            case Cmd.Quad(_, point):
                segs.append((current, cmd))
                current = point
            case Cmd.Cubic(_, _, point):
                segs.append((current, cmd))
                current = point
    if open:
        _flush_reversed(segs, path_b, current)
    path_a.clear()
    for cmd in path_b:
        path_a.append(cmd)
    path_b.clear()


def resolve_path(path: List[Cmd], unite: Bool, mut out: List[Cmd]) -> Bool:
    out.clear()
    for cmd in path:
        out.append(cmd)
    var path_b = List[Cmd]()
    return _resolve_into(out, path_b, unite)


def normalize_path(path: List[Cmd]) -> List[Cmd]:
    var path_a = path.copy()
    var path_b = List[Cmd]()
    var segs = List[Tuple[Tuple[Float64, Float64], Cmd]]()
    _normalize_into(path_a, path_b, segs)
    return path_a^
