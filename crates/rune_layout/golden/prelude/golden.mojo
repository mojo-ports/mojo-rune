# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout (golden driver, no upstream file)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the scratch helpers: prints the same lines as driver_main.rs (Rust), one per call.

Usage: see build.sh (`build.sh <workdir>` builds both drivers and diffs their output)."""
from std.memory import bitcast
from rune_layout.geom import Opt, Size, Rect, Point, AvailableSpace
from rune_layout.length import Len
from rune_layout.types import FlexDirection, FlexWrap, Overflow
from rune_layout.scratch.helpers import (
    dir_main_axis_horizontal,
    dir_cross_axis_horizontal,
    wrap_is_multi_line,
    wrap_is_reverse,
    overflow_auto_min,
    sum_axis_gaps,
    size_main_axis,
    size_cross_axis,
    size_with_main_axis,
    size_with_cross_axis,
    rect_main_start,
    rect_main_end,
    rect_cross_start,
    rect_cross_end,
    rect_main_axis_sum,
    rect_cross_axis_sum,
    point_main_axis,
    point_cross_axis,
    SizingKeywordResolution,
    resolve_sizing_keyword,
)


def h(v: Float32) -> String:
    """Raw f32 bits as 8 hex digits (same text as Rust `{:08x}` of `to_bits()`)."""
    var u = bitcast[DType.uint32](v)
    var digits = String("0123456789abcdef")
    var o = String("")
    for k in range(8):
        o += String(digits[byte=Int((u >> UInt32(28 - 4 * k)) & 0xF)])
    return o


def opt_s(v: Opt) -> String:
    return h(v.v) if v.s else String("-")


def ax(horizontal: Bool) -> String:
    return String("H") if horizontal else String("V")


def sz(w: Float32, hh: Float32) -> String:
    return h(w) + String(":") + h(hh)


def rc(r: Rect[Float32]) -> String:
    return h(r.left) + String(":") + h(r.right) + String(":") + h(r.top) + String(":") + h(r.bottom)


def av(a: AvailableSpace) -> String:
    if a.kind == 0:
        return String("D") + h(a.v)
    if a.kind == 1:
        return String("MIN")
    return String("MAX")


def flag(b: Bool) -> String:
    return String("1") if b else String("0")


def vals() -> List[Float32]:
    var v = List[Float32]()
    v.append(-3.5)
    v.append(-1.0)
    v.append(0.0)
    v.append(0.25)
    v.append(1.0)
    v.append(2.5)
    v.append(7.0)
    v.append(100.0)
    v.append(0.5)
    return v^


def main() raises:
    var vs = vals()
    var fds = List[FlexDirection]()
    fds.append(FlexDirection.Row)
    fds.append(FlexDirection.Column)
    fds.append(FlexDirection.RowReverse)
    fds.append(FlexDirection.ColumnReverse)
    var wraps = List[FlexWrap]()
    wraps.append(FlexWrap.NoWrap)
    wraps.append(FlexWrap.Wrap)
    wraps.append(FlexWrap.WrapReverse)
    var overflows = List[Overflow]()
    overflows.append(Overflow.Visible)
    overflows.append(Overflow.Clip)
    overflows.append(Overflow.Hidden)
    overflows.append(Overflow.Scroll)

    # A: axis of direction, sum_axis_gaps
    for fi in range(4):
        var fd = fds[fi]
        for n in range(8):
            for g in range(9):
                print(
                    "A", fi, n, g,
                    ax(dir_main_axis_horizontal(fd)),
                    ax(dir_cross_axis_horizontal(fd)),
                    h(sum_axis_gaps(vs[g], n)),
                )

    # B: wrap and overflow predicates
    for wi in range(3):
        for oi in range(4):
            var w = wraps[wi]
            var ov = overflows[oi]
            var auto_min = overflow_auto_min(ov)
            print("B", wi, oi, flag(wrap_is_multi_line(w)), flag(wrap_is_reverse(w)), opt_s(auto_min))

    # C: Size main/cross accessors and with_* setters
    for fi in range(4):
        var fd = fds[fi]
        for wi in range(9):
            for hi in range(9):
                var s = Size[Float32](vs[wi], vs[hi])
                var v = vs[(wi + hi) % 9]
                var mw = size_with_main_axis(s, fd, v)
                var cw = size_with_cross_axis(s, fd, v)
                print(
                    "C", fi, wi, hi,
                    h(size_main_axis(s, fd)),
                    h(size_cross_axis(s, fd)),
                    sz(mw.width, mw.height),
                    sz(cw.width, cw.height),
                )

    # D: Rect edge accessors and axis sums; E: the whole rect and its sums
    for fi in range(4):
        var fd = fds[fi]
        for a in range(9):
            for b in range(9):
                for c in range(9):
                    var d = (a * 3 + b * 5 + c * 7) % 9
                    var r = Rect[Float32](vs[a], vs[b], vs[c], vs[d])
                    print(
                        "D", fi, a, b, c, d,
                        h(rect_main_start(r, fd)),
                        h(rect_main_end(r, fd)),
                        h(rect_cross_start(r, fd)),
                        h(rect_cross_end(r, fd)),
                    )
                    print(
                        "E", fi, rc(r),
                        h(rect_main_axis_sum(r, fd)),
                        h(rect_cross_axis_sum(r, fd)),
                    )

    # F: Point axis accessors
    for fi in range(4):
        var fd = fds[fi]
        for x in range(9):
            for y in range(9):
                var p = Point[Float32](vs[x], vs[y])
                print("F", fi, x, y, h(point_main_axis(p, fd)), h(point_cross_axis(p, fd)))

    # G: resolve_sizing_keyword over tag, value, stretch and basis (None or two values)
    for ti in range(9):
        for v in range(9):
            var x = vs[v]
            var style: Len
            if ti == 0:
                style = Len.length(x)
            elif ti == 1:
                style = Len.percent(x)
            elif ti == 2:
                style = Len.auto()
            elif ti == 3:
                style = Len.min_content()
            elif ti == 4:
                style = Len.max_content()
            elif ti == 5:
                style = Len.fit_content_px(x)
            elif ti == 6:
                style = Len.fit_content_percent(x)
            elif ti == 7:
                style = Len.fit_content()
            else:
                style = Len.stretch()
            for s in range(3):
                for b in range(3):
                    var stretch = Opt.none()
                    if s == 1:
                        stretch = Opt.of(x)
                    elif s == 2:
                        stretch = Opt.of(vs[(v + 4) % 9])
                    var basis = Opt.none()
                    if b == 1:
                        basis = Opt.of(x)
                    elif b == 2:
                        basis = Opt.of(vs[(v + 2) % 9])
                    var res = resolve_sizing_keyword(style, stretch, basis)
                    var out = String("-")
                    if res.present:
                        if res.measure:
                            out = String("M") + av(res.space)
                        else:
                            out = String("X") + h(res.exact)
                    print("G", ti, v, s, b, out)
