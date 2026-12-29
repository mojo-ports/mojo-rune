# Golden driver for shared types 86.1: prints Anchor.effective_margin, explicit_target and scope_key
# for the same 2000 generated cases as main.rs (xorshift64 stream, same pick rules), in the same
# text format. Floats are printed as f32 bit patterns in hex; `-` is None or the empty key, `~` is
# a scope key of None.
#
# Run: `sh crates/rune_el/golden/shared_types_86_1/run.sh`.
from std.memory import bitcast

from rune_el.el_el import ElAlign
from rune_el.shared_types_86_1 import Anchor, Side, F4


struct Rng:
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x


def hex8(v: UInt32) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 28
    while shift >= 0:
        var d = Int((v >> UInt32(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def fb(v: Float32) -> String:
    return hex8(bitcast[DType.uint32](v))


def special(i: Int) -> Float32:
    # Same bit patterns as main.rs.
    if i == 0:
        return bitcast[DType.float32](UInt32(0x7FC00000))
    if i == 1:
        return bitcast[DType.float32](UInt32(0x7F800000))
    if i == 2:
        return bitcast[DType.float32](UInt32(0xFF800000))
    if i == 3:
        return bitcast[DType.float32](UInt32(0x80000000))
    if i == 4:
        return bitcast[DType.float32](UInt32(0x7F7FFFFF))
    if i == 5:
        return bitcast[DType.float32](UInt32(0xFF7FFFFF))
    return bitcast[DType.float32](UInt32(0x00000001))


def pick_f(mut r: Rng) -> Float32:
    var a = r.next()
    var b = r.next()
    if (a >> 20) % 12 == 0:
        return special(Int((a >> 32) % 7))
    var n = Int(b % 4001) - 2000
    return Float32(n) / 4.0


def side_of(i: Int) -> Side:
    if i == 0:
        return Side.Top
    if i == 1:
        return Side.Bottom
    if i == 2:
        return Side.Left
    return Side.Right


def align_of(i: Int) -> ElAlign:
    if i == 0:
        return ElAlign.Start
    if i == 1:
        return ElAlign.Center
    return ElAlign.End


def main() raises:
    var keys = List[String]()
    keys.append("")
    keys.append("save")
    keys.append("a")
    var r = Rng(0x9E3779B97F4A7C15)
    for _ in range(2000):
        var key_idx = Int(r.next() % 3)
        var has_rect = r.next() % 2 == 1
        var x = pick_f(r)
        var y = pick_f(r)
        var w = pick_f(r)
        var h = pick_f(r)
        var side_i = Int(r.next() % 4)
        var align_i = Int(r.next() % 3)
        var margin = pick_f(r)
        var rect = F4(x, y, w, h)
        var a = Anchor(
            keys[key_idx],
            has_rect,
            rect,
            side_of(side_i),
            align_of(align_i),
            4.0,
            margin,
            False,
            False,
            True,
            False,
            True,
            True,
            True,
        )
        var eff = a.effective_margin()
        var tgt_ok_tgt = a.explicit_target()
        var tgt = String("-")
        if tgt_ok_tgt[0]:
            var t = tgt_ok_tgt[1]
            tgt = (
                fb(t[0]) + " " + fb(t[1]) + " " + fb(t[2]) + " " + fb(t[3])
            )
        var sc = a.scope_key()
        var scope = String("~")
        if sc[0]:
            if sc[1] == "":
                scope = String("-")
            else:
                scope = sc[1]
        var line = String(key_idx) + " " + String(Int(has_rect)) + " " + fb(x) + " " + fb(y) + " " + fb(w) + " " + fb(h)
        line += " " + String(side_i) + " " + String(align_i) + " " + fb(margin)
        line += " | " + fb(eff) + " | " + tgt + " | " + scope
        print(line)
