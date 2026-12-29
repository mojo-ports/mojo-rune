# Golden driver for the Myers diff port (step 132.10). Mirrors golden_rust.rs line for line:
# same generator, same call order, same output format. Run by run.sh in this directory.
from rune_headless.diff.myers import diff, Op


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def gen_seq(mut g: G, cap: UInt64, k: UInt64) -> List[UInt8]:
    var len = g.n() % cap
    var v = List[UInt8]()
    for _ in range(Int(len)):
        var item = UInt8(Int(g.n() % k))
        v.append(item)
    return v^


def main():
    var g = G(20260102)
    for _ in range(1000):
        var k = 1 + g.n() % 6
        var a = gen_seq(g, 60, k)
        var mode = g.n() % 3
        var b: List[UInt8]
        if mode == 0:
            b = gen_seq(g, 60, k)
        else:
            b = a.copy()
            var m = g.n() % 6
            for _ in range(Int(m)):
                var op = g.n() % 3
                var item = UInt8(Int(g.n() % k))
                if op == 0:
                    var pos = g.n() % (UInt64(len(b)) + 1)
                    b.insert(Int(pos), item)
                elif len(b) > 0:
                    var pos = Int(g.n() % UInt64(len(b)))
                    if op == 1:
                        _ = b.pop(pos)
                    else:
                        b[pos] = item
        print("P " + String(len(a)) + " " + String(len(b)))
        for op in diff(a, b):
            match op:
                case Op.Equal(e):
                    print("E " + String(e.old) + " " + String(e.new) + " " + String(e.len))
                case Op.Delete(d):
                    print("D " + String(d.old) + " " + String(d.len))
                case Op.Insert(i):
                    print("I " + String(i.new) + " " + String(i.len))
