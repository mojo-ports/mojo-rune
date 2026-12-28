# Golden driver for the math/wire port (step 140.5). Mirrors golden_rust.rs line for line: same
# generator, same call order, same output format. Run by run.sh in this directory.
from std.memory import bitcast

from rune_kit_core.math.wire import DisplayItem, PathCmd, decode


struct G(Movable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def p(mut self, k: Int) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return Int(self.s % UInt64(k))


def _coords() -> List[UInt32]:
    var t = List[UInt32]()
    for v in [
        0x0000_0000, 0x3F80_0000, 0x4148_0000, 0xBF80_0000, 0x4680_0000, 0x4680_0100, 0x7F80_0000,
        0x7FC0_0000, 0x8000_0000, 0x42C8_0000, 0x42C9_0000, 0x4040_0000, 0x4780_0000, 0xC680_0000,
        0x3C23_D70A,
    ]:
        t.append(UInt32(v))
    return t^


def _good_coords() -> List[UInt32]:
    var t = List[UInt32]()
    for v in [
        0x0000_0000, 0x3F80_0000, 0x4148_0000, 0x42C8_0000, 0x42C9_0000, 0x4040_0000, 0x8000_0000,
        0x3C23_D70A, 0x3C23_D709, 0x4000_0000,
    ]:
        t.append(UInt32(v))
    return t^


def _scales() -> List[UInt32]:
    var t = List[UInt32]()
    for v in [
        0x3C23_D70A, 0x3F80_0000, 0x42C8_0000, 0x42C9_0000, 0x3C23_D709, 0x4000_0000, 0x3C00_0000,
        0x7F80_0000,
    ]:
        t.append(UInt32(v))
    return t^


def _good_scales() -> List[UInt32]:
    var t = List[UInt32]()
    for v in [0x3C23_D70A, 0x3F80_0000, 0x42C8_0000, 0x4000_0000]:
        t.append(UInt32(v))
    return t^


def _chars() -> List[UInt32]:
    var t = List[UInt32]()
    for v in [65, 0x1F600, 0xD800, 0x11_0000, 0x10_FFFF, 0, 0xE9, 0x20]:
        t.append(UInt32(v))
    return t^


def _cmd_counts() -> List[Int]:
    return [0, 1, 2, 3, 5, 40, 16385]


def _font_pool() -> List[String]:
    var v = List[String]()
    v.append("Math-Italic")
    v.append("")
    v.append("a b")
    v.append("caf" + chr(233))
    v.append("x")
    v.append("Sans" + chr(127))
    v.append("a" * 64)
    v.append("b" * 65)
    return v^


def _put_u32(mut v: List[UInt8], x: UInt32):
    v.append(UInt8(x & 0xFF))
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8((x >> 16) & 0xFF))
    v.append(UInt8((x >> 24) & 0xFF))


def _put_coord(mut g: G, mut v: List[UInt8], coords: List[UInt32], good: List[UInt32]):
    if g.p(8) == 0:
        _put_u32(v, coords[g.p(len(coords))])
    else:
        _put_u32(v, good[g.p(len(good))])


def _put_rgba(mut g: G, mut v: List[UInt8]):
    for _ in range(4):
        v.append(UInt8(g.p(256)))


def _put_item(
    mut g: G,
    mut v: List[UInt8],
    coords: List[UInt32],
    good: List[UInt32],
    scales: List[UInt32],
    good_scales: List[UInt32],
    chars: List[UInt32],
    cmd_counts: List[Int],
    pool: List[String],
):
    var kind = g.p(6)
    v.append(UInt8(kind))
    if kind == 0:
        _put_coord(g, v, coords, good)
        _put_coord(g, v, coords, good)
        if g.p(4) == 0:
            _put_u32(v, scales[g.p(len(scales))])
        else:
            _put_u32(v, good_scales[g.p(len(good_scales))])
        _put_u32(v, chars[g.p(len(chars))])
        _put_rgba(g, v)
        var fb = pool[g.p(len(pool))].as_bytes()
        v.append(UInt8(len(fb)))
        for k in range(len(fb)):
            v.append(fb[k])
    elif kind == 1:
        for _ in range(4):
            _put_coord(g, v, coords, good)
        _put_rgba(g, v)
        v.append(UInt8(g.p(3)))
    elif kind == 2:
        for _ in range(4):
            _put_coord(g, v, coords, good)
        _put_rgba(g, v)
    elif kind == 3:
        _put_coord(g, v, coords, good)
        _put_coord(g, v, coords, good)
        v.append(UInt8(g.p(3)))
        _put_rgba(g, v)
        var cc = cmd_counts[g.p(len(cmd_counts))]
        _put_u32(v, UInt32(cc))
        if cc <= 40:
            for _ in range(cc):
                var ck = g.p(6)
                v.append(UInt8(ck))
                var args = 0
                if ck == 0 or ck == 1:
                    args = 2
                elif ck == 2:
                    args = 4
                elif ck == 3:
                    args = 6
                for _ in range(args):
                    _put_coord(g, v, coords, good)


def _gen_input(
    mut g: G,
    coords: List[UInt32],
    good: List[UInt32],
    scales: List[UInt32],
    good_scales: List[UInt32],
    chars: List[UInt32],
    cmd_counts: List[Int],
    pool: List[String],
) -> List[UInt8]:
    var v = List[UInt8]()
    if g.p(10) == 0:
        var n = g.p(40)
        for _ in range(n):
            v.append(UInt8(g.p(256)))
        return v^
    var magic = "XM01" if g.p(25) == 0 else "RM01"
    var mb = magic.as_bytes()
    for k in range(len(mb)):
        v.append(mb[k])
    _put_coord(g, v, coords, good)
    _put_coord(g, v, coords, good)
    _put_coord(g, v, coords, good)
    var n_items = g.p(6)
    var body = List[UInt8]()
    var count = UInt32(n_items)
    for _ in range(n_items):
        _put_item(g, body, coords, good, scales, good_scales, chars, cmd_counts, pool)
    if g.p(12) == 0:
        count += 1
    _put_u32(v, count)
    v.extend(body^)
    var m = g.p(10)
    if m == 0:
        v.append(0)
    elif m == 1:
        if len(v) > 0:
            _ = v.pop()
    return v^


def _bits(x: Float32) -> String:
    return String(bitcast[DType.uint32](x))


def _rgba(c: DisplayItem) -> String:
    return String(c.color.c0) + " " + String(c.color.c1) + " " + String(c.color.c2) + " " + String(c.color.c3)


def main():
    var coords = _coords()
    var good = _good_coords()
    var scales = _scales()
    var good_scales = _good_scales()
    var chars = _chars()
    var cmd_counts = _cmd_counts()
    var pool = _font_pool()
    var g = G(7)
    for i in range(1500):
        var bytes = _gen_input(g, coords, good, scales, good_scales, chars, cmd_counts, pool)
        var r = decode(bytes)
        if not r:
            print("I" + String(i) + " none")
            continue
        var d = r.value().copy()
        print(
            "I" + String(i) + " ok " + _bits(d.width) + " " + _bits(d.height) + " " + _bits(d.depth) + " "
            + String(len(d.items))
        )
        for idx in range(len(d.items)):
            var it = d.items[idx].copy()
            if it.kind == 0:
                print(
                    "G " + _bits(it.x) + " " + _bits(it.y) + " " + _bits(it.scale) + " "
                    + String(it.char_code) + " " + _rgba(it) + " " + it.font
                )
            elif it.kind == 1:
                print(
                    "L " + _bits(it.x) + " " + _bits(it.y) + " " + _bits(it.width) + " "
                    + _bits(it.thickness) + " " + _rgba(it) + " " + String(1 if it.dashed else 0)
                )
            elif it.kind == 2:
                print(
                    "R " + _bits(it.x) + " " + _bits(it.y) + " " + _bits(it.width) + " "
                    + _bits(it.height) + " " + _rgba(it)
                )
            else:
                print(
                    "P " + _bits(it.x) + " " + _bits(it.y) + " " + String(1 if it.fill else 0) + " "
                    + _rgba(it) + " " + String(len(it.commands))
                )
                for ci in range(len(it.commands)):
                    var c = it.commands[ci].copy()
                    if c.kind == 0:
                        print("C 0 " + _bits(c.a) + " " + _bits(c.b))
                    elif c.kind == 1:
                        print("C 1 " + _bits(c.a) + " " + _bits(c.b))
                    elif c.kind == 2:
                        print("C 2 " + _bits(c.a) + " " + _bits(c.b) + " " + _bits(c.c) + " " + _bits(c.d))
                    elif c.kind == 3:
                        print(
                            "C 3 " + _bits(c.a) + " " + _bits(c.b) + " " + _bits(c.c) + " " + _bits(c.d)
                            + " " + _bits(c.e) + " " + _bits(c.f)
                        )
                    else:
                        print("C 4")
