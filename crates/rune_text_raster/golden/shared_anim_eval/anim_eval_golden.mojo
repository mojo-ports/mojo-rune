# Golden driver for shared/anim_eval.mojo (52.4 anim eval). Mirrors main.rs line for line:
# same generator, same call order, same output format. Floats are printed as f32 bit patterns
# (NaN as `nan`). Run by run.sh in this directory.
from std.math import isnan, inf, nan
from rune_svg.geom import Transform
from rune_text_raster.shared.anim_eval import (
    LayerPool,
    NodeOverrides,
    local_ctm_is_safe,
)


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def f(mut self) -> Float32:
        var k = self.n() % 24
        if k == 0:
            return 0.0
        if k == 1:
            var z = Float32(0.0)
            return -z
        if k == 2:
            return nan[DType.float32]()
        if k == 3:
            return inf[DType.float32]()
        if k == 4:
            return -inf[DType.float32]()
        if k == 5:
            return 64.0
        if k == 6:
            return -64.0
        if k == 7:
            return 4096.0
        if k == 8:
            return -4096.0
        if k == 9:
            return 64.00001
        if k == 10:
            return 4096.5
        var m = self.n() % 4001
        return (Float32(Int(m)) - 2000.0) / 16.0

    def unit(mut self) -> Float32:
        var m = self.n() % 1001
        return Float32(Int(m)) / 1000.0

    def tr(mut self) -> Transform:
        var xx = self.f()
        var xy = self.f()
        var yx = self.f()
        var yy = self.f()
        var x = self.f()
        var y = self.f()
        return Transform(xx, xy, yx, yy, x, y)


def b(x: Float32) -> String:
    if isnan(x):
        return "nan"
    return String(x.to_bits[DType.uint32]())


def opt_b(x: Optional[Float32]) -> String:
    if x:
        return b(x.value())
    return "none"


def tr_b(t: Optional[Transform]) -> String:
    if not t:
        return "none"
    var v = t.value()
    return (
        b(v.xx) + " " + b(v.xy) + " " + b(v.yx) + " " + b(v.yy) + " " + b(v.x) + " " + b(v.y)
    )


def main():
    var g = G(1)

    # Part A: local_ctm_is_safe over 2000 random transforms.
    for _ in range(2000):
        var t = g.tr()
        print("A", 1 if local_ctm_is_safe(t) else 0)

    # Part B: LayerPool push, paint, pop and reset sequences, 1000 scenarios.
    for s in range(1000):
        var length = Int(1 + g.n() % 12)
        var pool = LayerPool()
        var acc = List[UInt8](length=length, fill=UInt8(0))
        var ops = 1 + g.n() % 12
        for _ in range(Int(ops)):
            var op = g.n() % 6
            if op <= 1:
                var a = g.unit()
                pool.push(length, a)
            elif op <= 3:
                var idx = Int(g.n() % UInt64(length))
                var v = UInt8(g.n() % 256)
                if pool.depth() > 0:
                    var d = pool.active
                    pool.slots[d - 1][idx] = v
                else:
                    acc[idx] = v
            elif op == 4:
                pool.pop_into(acc)
            else:
                pool.reset()
            print("P", s, op, pool.depth())
        while pool.depth() > 0:
            pool.pop_into(acc)
        var row = String("")
        for i in range(length):
            if i > 0:
                row += " "
            row += String(Int(acc[i]))
        print("B", s, pool.depth(), row)

    # Part C: NodeOverrides apply, clear and resolve sequences, 1000 scenarios.
    for s in range(1000):
        var ov = NodeOverrides()
        var ops = 1 + g.n() % 10
        for _ in range(Int(ops)):
            var op = g.n() % 4
            if op == 0:
                var slot = Int(g.n() % 18)
                var v = g.f()
                var sum = g.n() % 2 == 0
                ov.apply_num(slot, v, sum)
            elif op == 1:
                var t = g.tr()
                var sum = g.n() % 2 == 0
                ov.apply_transform(t, sum)
            elif op == 2:
                ov.clear()
        var slot = Int(g.n() % 18)
        var base = g.f()
        var r = ov.resolve(slot, base)
        var has_opt = g.n() % 2 == 0
        var obase = g.f()
        var opt = Optional[Float32](obase) if has_opt else Optional[Float32]()
        var ro = ov.resolve_opt(slot, opt)
        var tb = g.tr()
        var rt = ov.resolve_transform(tb)
        print("C", s, b(r), opt_b(ro), tr_b(rt))
