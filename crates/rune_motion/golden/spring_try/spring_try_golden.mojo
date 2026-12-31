"""Golden driver for rune_motion spring.mojo fallible constructors (58.9 / 58.11, try_* forms).

Mirror of golden/spring_try/main.rs: the same MINSTD generator, the same 6,000 cases (5 constructors
x 1,200), and the same output lines. run.sh compares the two outputs byte for byte.
"""
from std.memory import bitcast
from rune_motion.spring import Spring


def nxt(mut s: Int) -> Int:
    s = s * 48271 % 2147483647
    return s


def special(i: Int) -> Int:
    if i == 0:
        return 0x00000000
    if i == 1:
        return 0x80000000
    if i == 2:
        return 0x00000001
    if i == 3:
        return 0x00800000
    if i == 4:
        return 0x7F800000
    if i == 5:
        return 0xFF800000
    if i == 6:
        return 0x7FC00000
    if i == 7:
        return 0x3F800000
    if i == 8:
        return 0xBF800000
    if i == 9:
        return 0x3F000000
    if i == 10:
        return 0x358637BD
    if i == 11:
        return 0x461C4000
    return 0x7F7FFFFF


def f32_of_bits(b: Int) -> Float32:
    return bitcast[DType.float32](UInt32(b))


def bits_of(x: Float32) -> Int:
    return Int(x.to_bits[DType.uint32]())


def rbits(mut s: Int) -> Int:
    var a = nxt(s)
    var b = nxt(s)
    return (a ^ (b << 11)) & 0xFFFFFFFF


def structured(mut s: Int) -> Float32:
    var exp = 100 + nxt(s) % 60
    var mant = nxt(s) % 8388608
    var sign = nxt(s) % 2
    return f32_of_bits((sign << 31) | (exp << 23) | mant)


def gen_dur(mut s: Int) -> Float32:
    var m = nxt(s) % 5
    if m == 0:
        var u = Float64(nxt(s) % 1000001) / 1000000.0
        return Float32(u * 20000.0 - 2.0)
    if m == 1:
        return f32_of_bits(special(nxt(s) % 13))
    if m == 2:
        return f32_of_bits(rbits(s))
    if m == 3:
        return structured(s)
    var u = Float64(nxt(s) % 1000001) / 1000000.0
    return Float32(u)


def gen_bounce(mut s: Int) -> Float32:
    var m = nxt(s) % 4
    if m == 0:
        var u = Float64(nxt(s) % 1000001) / 1000000.0
        return Float32(u * 2.4 - 1.2)
    if m == 1:
        return f32_of_bits(special(nxt(s) % 13))
    if m == 2:
        var u = Float64(nxt(s) % 2000001) / 1000000.0
        return Float32(u - 1.0)
    return f32_of_bits(rbits(s))


def show(r: Optional[Spring]) -> String:
    if r:
        var sp = r.value()
        return "S " + String(bits_of(sp.duration)) + " " + String(bits_of(sp.bounce))
    return "N"


def main():
    var s = 12345
    for op in range(5):
        for cs in range(1200):
            var a = gen_dur(s)
            var line = String(op) + " " + String(cs) + " " + String(bits_of(a))
            if op == 0:
                var b = gen_bounce(s)
                line += " " + String(bits_of(b)) + " " + show(Spring.try_new(a, b))
            elif op == 1:
                var b = gen_bounce(s)
                line += " " + String(bits_of(b)) + " " + show(Spring.try_from_motion(a, b))
            elif op == 2:
                var b = gen_dur(s)
                line += " " + String(bits_of(b)) + " " + show(Spring.try_from_response(a, b))
            elif op == 3:
                var b = gen_dur(s)
                line += " " + String(bits_of(b)) + " " + show(Spring.try_from_omega_zeta(a, b))
            else:
                var b = gen_dur(s)
                var c = gen_dur(s)
                line += " " + String(bits_of(b)) + " " + String(bits_of(c))
                line += " " + show(Spring.try_from_stiffness_damping(a, b, c))
            print(line)
