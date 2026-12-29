# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/edge.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aaa edge golden driver (step 69.8): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.aaa.edge import Edge, build_edges_into
from rune_svg.path_data import PathBuilder

comptime N: Int = 1000
comptime KIND_LINE: Int = 0
comptime KIND_QUAD: Int = 1


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _coord(mut s: UInt64) -> Float32:
    return Float32(Int(_next(s) % 2001) - 1000) / 8.0


def _kind_num(kind: Int) -> Int:
    return kind


def _print_edge(e: Edge):
    var f = List[Int]()
    f.append(e.next)
    f.append(e.prev)
    f.append(e.x)
    f.append(e.dx)
    f.append(e.upper_x)
    f.append(e.y)
    f.append(e.upper_y)
    f.append(e.lower_y)
    f.append(e.dy)
    f.append(_kind_num(e.kind))
    f.append(e.curve_count)
    f.append(e.curve_shift)
    f.append(e.winding)
    f.append(e.qx)
    f.append(e.qy)
    f.append(e.qdx)
    f.append(e.qdy)
    f.append(e.qddx)
    f.append(e.qddy)
    f.append(e.qdddx)
    f.append(e.qdddy)
    f.append(e.last_x)
    f.append(e.last_y)
    f.append(e.snapped_x)
    f.append(e.snapped_y)
    f.append(e.to_fixed_shift)
    var line = String()
    for i in range(len(f)):
        if i > 0:
            line += " "
        line += String(f[i])
    print(line)


def main() raises:
    var s: UInt64 = 88172645463325252
    for i in range(N):
        var b = PathBuilder()
        var nops = 1 + Int(_next(s) % 8)
        for _ in range(nops):
            var op = _next(s) % 7
            if op == 0 or op == 1:
                var x = _coord(s)
                var y = _coord(s)
                b.move_to(x, y)
            elif op == 2 or op == 3:
                var x = _coord(s)
                var y = _coord(s)
                b.line_to(x, y)
            elif op == 4:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                b.quad_to(x1, y1, x, y)
            elif op == 5:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x2 = _coord(s)
                var y2 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                b.cubic_to(x1, y1, x2, y2, x, y)
            else:
                b.close()
        var p_opt = b^.finish()
        if not p_opt:
            print("case", i, "none")
            continue
        var p = p_opt.value().copy()
        var edges = List[Edge]()
        build_edges_into(p, edges)
        print("case", i, "n=" + String(len(edges)))
        for k in range(len(edges)):
            _print_edge(edges[k])


