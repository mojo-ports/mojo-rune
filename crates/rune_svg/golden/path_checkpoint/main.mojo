# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/mod.rs
# (PathBuilder::checkpoint and restore, step 69.16 S1). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path checkpoint golden driver: prints the same text as src/main.rs; run.sh diffs them."""

from std.memory import bitcast

from rune_svg.geom import Point
from rune_svg.path_data import (
    PathBuilder,
    VERB_MOVE,
    VERB_LINE,
    VERB_QUAD,
    VERB_CUBIC,
    VERB_CONIC,
    VERB_CLOSE,
)

comptime N: Int = 300


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _hex8(bits: UInt32) -> String:
    var out = String()
    for i in range(8):
        var shift = UInt32(28 - 4 * i)
        var nib = Int((bits >> shift) & UInt32(15))
        var c = nib + 48 if nib < 10 else nib + 87
        out += chr(c)
    return out


def _h(x: Float32) -> String:
    return _hex8(bitcast[DType.uint32](x))


def _coord(mut s: UInt64) -> Float32:
    var v = Float32(Int(_next(s) % UInt64(2001)))
    return (v - 1000.0) / 16.0


def _weight(k: Int) -> Float32:
    if k == 0:
        return 0.5
    if k == 1:
        return 2.0
    if k == 2:
        return 0.25
    if k == 3:
        return 1.0
    if k == 4:
        return 0.0
    return 3.0


def _verb_char(v: Int) -> String:
    if v == VERB_MOVE:
        return "M"
    if v == VERB_LINE:
        return "L"
    if v == VERB_QUAD:
        return "Q"
    if v == VERB_CUBIC:
        return "C"
    if v == VERB_CONIC:
        return "K"
    return "Z"


def _op(mut b: PathBuilder, mut s: UInt64):
    var kind = Int(_next(s) % UInt64(6))
    if kind == 0:
        var x = _coord(s)
        var y = _coord(s)
        b.move_to(x, y)
    elif kind == 1:
        var x = _coord(s)
        var y = _coord(s)
        b.line_to(x, y)
    elif kind == 2:
        var x1 = _coord(s)
        var y1 = _coord(s)
        var x = _coord(s)
        var y = _coord(s)
        b.quad_to(x1, y1, x, y)
    elif kind == 3:
        var x1 = _coord(s)
        var y1 = _coord(s)
        var x2 = _coord(s)
        var y2 = _coord(s)
        var x = _coord(s)
        var y = _coord(s)
        b.cubic_to(x1, y1, x2, y2, x, y)
    elif kind == 4:
        var x1 = _coord(s)
        var y1 = _coord(s)
        var x = _coord(s)
        var y = _coord(s)
        var w = _weight(Int(_next(s) % UInt64(6)))
        b.conic_to(x1, y1, x, y, w)
    else:
        b.close()


def _dump(label: String, b: PathBuilder):
    var verbs = String()
    for v in b.verbs:
        verbs += _verb_char(v)
    var pts = String()
    for i in range(len(b.points)):
        if i > 0:
            pts += " "
        pts += _h(b.points[i].x) + "," + _h(b.points[i].y)
    var ws = String()
    for i in range(len(b.weights)):
        if i > 0:
            ws += " "
        ws += _h(b.weights[i])
    print(label + " verbs=" + verbs + " points=[" + pts + "] weights=[" + ws + "]")


def main() raises:
    for i in range(N):
        var s = UInt64(i + 1) * UInt64(2654435761) + UInt64(12345)
        var b = PathBuilder()
        b.set_keep_conics(True)
        var nops = 1 + Int(_next(s) % UInt64(6))
        for _ in range(nops):
            _op(b, s)
        _dump("pre " + String(i), b)
        var cp = b.checkpoint()
        var nmore = 1 + Int(_next(s) % UInt64(6))
        for _ in range(nmore):
            _op(b, s)
        _dump("more " + String(i), b)
        b.restore(cp)
        _dump("restored " + String(i), b)
        var x = _coord(s)
        var y = _coord(s)
        b.line_to(x, y)
        _dump("after " + String(i), b)
