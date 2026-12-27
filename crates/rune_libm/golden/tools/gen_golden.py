import sys
N = 320000
U = "sin cos tan exp expm1 exp2 ln log2 log10 log1p atan asin acos cbrt sinh cosh tanh erf sqrt floor ceil trunc round rint roundeven fabs".split()
B = "pow atan2 hypot copysign".split()
UF = "sinf cosf tanf expf expm1f exp2f lnf logf log2f log10f log1pf atanf asinf acosf cbrtf sinhf coshf tanhf erff sqrtf floorf ceilf truncf roundf rintf roundevenf fabsf".split()
BF = "powf atan2f hypotf copysignf".split()
# (kind, name)
specs = [("u", n) for n in U] + [("u", "log")] + [("sincos", "sincos")] + [("b", n) for n in B] + [("t", "fma"), ("ld", "ldexp"), ("ld", "scalbn"), ("fr", "frexp")]
specs += [("uf", n) for n in UF] + [("sincosf", "sincosf")] + [("bf", n) for n in BF] + [("tf", "fmaf"), ("ldf", "ldexpf"), ("ldf", "scalbnf"), ("frf", "frexpf")]
EDGES = [0x0, 0x8000000000000000, 0x3ff0000000000000, 0xbff0000000000000, 0x4000000000000000, 0xc000000000000000,
 0x3fe0000000000000, 0xbfe0000000000000, 0x3ff8000000000000, 0x4004000000000000, 0xc004000000000000, 0x3fdfffffffffffff,
 0x1, 0x8000000000000001, 0x2, 0x000fffffffffffff, 0x0010000000000000, 0x800fffffffffffff, 0x8010000000000000,
 0x7fefffffffffffff, 0xffefffffffffffff, 0x7ff0000000000000, 0xfff0000000000000, 0x7ff8000000000000, 0xfff8000000000000,
 0x7ff0000000000001, 0x4330000000000000, 0x432fffffffffffff, 0x4340000000000000, 0xc330000000000000,
 0x400921fb54442d18, 0x3ff921fb54442d18, 0x3fe921fb54442d18, 0x401921fb54442d18, 0xc00921fb54442d18,
 0x4086232bdd7abcd2, 0x40862e42fefa39ef, 0x40862e42fefa39f0, 0x4086300000000000, 0xc0874910d52d3052, 0xc087480000000000, 0xc086232bdd7abcd2,
 0x408ff80000000000, 0x4090000000000000, 0xc090c80000000000, 0xc08ff00000000000, 0x4044000000000000, 0xc044000000000000, 0x4049000000000000, 0xc049000000000000,
 0x403c000000000000, 0x4034000000000000, 0x4018000000000000, 0x3ddb7cdfd9d7bdbb, 0x3e30000000000000, 0x3e40000000000000, 0x3dd0000000000000, 0x3c80000000000000, 0x3c70000000000000, 0x3c60000000000000,
 0x3fe6a09e667f3bcd, 0x3ff6a09e667f3bcd, 0x3fe6a09e667f3bcc, 0x3fda827999fcef32, 0xbfd2bec33018867, 0xbfd2bec330188670,
 0x4141c3737e08000, 0x4341c37937e08000, 0x4415af1d78b58c40, 0x4415af1d78b58c41, 0x3ff0000000000001, 0x3fefffffffffffff,
 0x7e37e43c8800759c, 0x7506ac5b262ca1ff, 0x54b249ad2594c37d, 0x412e848000000000, 0x4139_21fc00000000, 0x4120000000000000]
EDGES = [e & 0xFFFFFFFFFFFFFFFF for e in EDGES]
# multiples of 0.25 and their neighbours
import struct
def f2b(x): return struct.unpack('<Q', struct.pack('<d', x))[0]
for k in range(-48, 49):
    b = f2b(k * 0.25)
    EDGES += [b, b + 1, b - 1] if k != 0 else []
EDGES += [f2b(x) for x in [1e20, 1e-20, 1e300, 1e-300, 3.0, 10.0, 100.0, 710.0, 745.0, 0.1, 0.7, 5.5, 6.0, 20.0, 28.0]]
EDGES = [e & 0xFFFFFFFFFFFFFFFF for e in EDGES]
EDGES32 = [0x0, 0x80000000, 0x1, 0x007fffff, 0x00800000, 0x7f7fffff, 0xff7fffff, 0x7f800000, 0xff800000, 0x7fc00000, 0x7f800001, 0x3f800000, 0xbf800000, 0x4b000000, 0x3effffff, 0x31ffffff, 0x2effffff, 0x3f000000, 0x40490fdb, 0x42b17218, 0xc2cff1b5, 0x42b2d4fc]
NE = len(EDGES); NE32 = len(EDGES32)
print(NE, file=sys.stderr)
NDIM = {"u": 1, "sincos": 1, "uf": 1, "sincosf": 1, "b": 2, "bf": 2, "t": 3, "tf": 3, "ld": 2, "ldf": 2, "fr": 1, "frf": 1}
NS = {1: NE, 2: 64, 3: 20}  # edge indices used per dimension (cartesian)
NSF = {1: NE32, 2: 22, 3: 12}
LDN = [-2200, -2098, -1075, -1074, -1023, -1022, -300, -1, 0, 1, 52, 300, 1023, 1024, 2098, 2200]

def rust():
    o = []
    o.append("""use rune_libm as m;
use std::env;
const N: usize = %d;
const FNV: u64 = 0xcbf29ce484222325;
const P: u64 = 0x100000001b3;
fn nxt(st: &mut u64) -> u64 { *st = st.wrapping_add(0x9e3779b97f4a7c15); let mut z = *st; z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9); z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb); z ^ (z >> 31) }
fn gen(st: &mut u64, mode: usize) -> f64 {
    let r = nxt(st);
    match mode {
        0 => f64::from_bits(r),
        1 => ((r >> 11) as f64 * f64::from_bits(0x3ca0000000000000)) * 16.0 - 8.0,
        2 => { let e = (r %% 121) as i64 - 60; let r2 = nxt(st); f64::from_bits(((r2 >> 63) << 63) | (((1023 + e) as u64) << 52) | (r2 & 0x000fffffffffffff)) }
        _ => ((r %% 161) as i64 - 80) as f64 * 0.5,
    }
}
fn gen32(st: &mut u64, mode: usize) -> f32 { if mode == 0 { f32::from_bits((nxt(st) >> 32) as u32) } else { gen(st, mode) as f32 } }
fn c64(b: u64) -> u64 { if (b & 0x7ff0000000000000) == 0x7ff0000000000000 && (b & 0x000fffffffffffff) != 0 { 0x7ff8000000000000 } else { b } }
fn c32(b: u32) -> u64 { (if (b & 0x7f800000) == 0x7f800000 && (b & 0x007fffff) != 0 { 0x7fc00000 } else { b }) as u64 }
fn mix(h: u64, v: u64) -> u64 { (h ^ v).wrapping_mul(P) }
const EDGES: [u64; %d] = [%s];
const EDGES32: [u32; %d] = [%s];
const LDN: [i32; %d] = [%s];
fn main() {
    let args: Vec<String> = env::args().collect();
    let only = if args.len() > 1 { args[1].clone() } else { String::new() };
""" % (N, NE, ",".join(hex(e) for e in EDGES), NE32, ",".join(hex(e) for e in EDGES32), len(LDN), ",".join(map(str, LDN))))
    for kind, name in specs:
        o.append(emit_rust(kind, name))
    o.append("}\n")
    return "\n".join(o)

def idxs(kind, dims, f32):
    return None

def emit_rust(kind, name):
    d = NDIM[kind]; f32 = kind in ("uf", "sincosf", "bf", "tf", "ldf", "frf")
    ns = (NSF if f32 else NS)[d]
    E = "EDGES32" if f32 else "EDGES"
    ty = "f32" if f32 else "f64"
    cv = "c32" if f32 else "c64"
    s = []
    s.append("    if only.is_empty() || only == \"%s\" {" % name)
    s.append("    let full = !only.is_empty(); let mut h = FNV; let mut st: u64 = 12345; let mut cnt = 0u64;")
    total_edge = ns ** d
    s.append("    for i in 0..(%d + N) {" % total_edge)
    s.append("        let em = i < %d; let mut j = i;" % total_edge)
    s.append("        let md = i % 4; let md2 = (i / 4) % 4; let md3 = (i / 16) % 4;")
    ge = {"": ""}
    # argument construction
    args = []
    for k in range(d):
        if kind in ("ld", "ldf") and k == 1:
            args.append("n")
            continue
        mdk = ["md", "md2", "md3"][k]
        if f32:
            args.append("(if em { f32::from_bits(%s[(j %% %d) %% %d]) } else { gen32(&mut st, %s) })" % (E, ns, ns, mdk))
        else:
            args.append("(if em { f64::from_bits(%s[(j %% %d) %% %d]) } else { gen(&mut st, %s) })" % (E, ns, ns, mdk))
        s_idx = "j /= %d;" % ns
        args[-1] = "{ let v = %s; if em { j /= %d; } v }" % (args[-1], ns)
    if kind in ("ld", "ldf"):
        s.append("        let n: i32 = if em { LDN[(i / %d) %% %d] } else { ((nxt(&mut st) %% 4400) as i64 - 2200) as i32 };" % (ns, len(LDN)))
    for k, a in enumerate(args):
        if a == "n": continue
        s.append("        let a%d: %s = %s;" % (k, ty, a))
    call_args = ", ".join(("n" if a == "n" else "a%d" % k) for k, a in enumerate(args))
    fn = "m::" + name
    if kind in ("u", "uf", "b", "bf", "t", "tf", "ld", "ldf"):
        s.append("        let r = %s(%s);" % (fn, call_args))
        bits = "r.to_bits() as u64" if f32 else "r.to_bits()"
        s.append("        let rb = %s(r.to_bits()%s);" % (cv, ""))
        s.append("        h = mix(h, rb);")
        s.append("        if full { println!(\"{}\", fmt_line(&[%s], rb)); }" % ", ".join(("a%d.to_bits() as u64" % k) if a != "n" else "n as u32 as u64" for k, a in enumerate(args)))
    elif kind in ("sincos", "sincosf"):
        s.append("        let (r0, r1) = %s(%s);" % (fn, call_args))
        s.append("        let rb0 = %s(r0.to_bits()); let rb1 = %s(r1.to_bits());" % (cv, cv))
        s.append("        h = mix(mix(h, rb0), rb1);")
        s.append("        if full { println!(\"{:x} {:x} {:x}\", a0.to_bits() as u64, rb0, rb1); }")
    elif kind in ("fr", "frf"):
        s.append("        let (r0, r1) = %s(%s);" % (fn, call_args))
        s.append("        let rb0 = %s(r0.to_bits()); let rb1 = r1 as u32 as u64;" % cv)
        s.append("        h = mix(mix(h, rb0), rb1);")
        s.append("        if full { println!(\"{:x} {:x} {:x}\", a0.to_bits() as u64, rb0, rb1); }")
    s.append("        cnt += 1;")
    s.append("    }")
    s.append("    println!(\"%s {:x} {}\", h, cnt);" % name if False else "    if !full { println!(\"%s {:x} {}\", h, cnt); }" % name)
    s.append("    }")
    return "\n".join(s)

RUSTTAIL = "fn fmt_line(a: &[u64], r: u64) -> String { let mut s = String::new(); for x in a { s.push_str(&format!(\"{:x} \", x)); } s.push_str(&format!(\"{:x}\", r)); s }\n"

def mojo():
    o = []
    o.append("""from std.sys import argv
from std.memory import bitcast
from libm_bits import *
from libm_bits import round
from libm_pow import pow
from libm_fma import *
from libm_roots import *
from libm_exp import *
from libm_log import *
from libm_pow import *
from libm_trig import *
from libm_invtrig import *
from libm_hyper import *
from libm_erf import *

comptime N = %d
comptime FNV: UInt64 = 0xcbf29ce484222325
comptime P: UInt64 = 0x100000001b3

def make_edges() -> List[UInt64]:
    var e: List[UInt64] = [%s]
    return e^


def make_edges32() -> List[UInt32]:
    var e: List[UInt32] = [%s]
    return e^


def make_ldn() -> List[Int]:
    var e: List[Int] = [%s]
    return e^


def nxt(mut st: UInt64) -> UInt64:
    st = st + 0x9e3779b97f4a7c15
    var z = st
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb
    return z ^ (z >> 31)


def gen(mut st: UInt64, mode: Int) -> Float64:
    var r = nxt(st)
    if mode == 0:
        return bitcast[DType.float64](r)
    if mode == 1:
        return (Float64(r >> 11) * bitcast[DType.float64](UInt64(0x3ca0000000000000))) * 16.0 - 8.0
    if mode == 2:
        var e = Int(r %% 121) - 60
        var r2 = nxt(st)
        return bitcast[DType.float64](((r2 >> 63) << 63) | (UInt64(1023 + e) << 52) | (r2 & 0x000fffffffffffff))
    return Float64(Int(r %% 161) - 80) * 0.5


def gen32(mut st: UInt64, mode: Int) -> Float32:
    if mode == 0:
        return bitcast[DType.float32](UInt32(nxt(st) >> 32))
    return Float32(gen(st, mode))


def c64(b: UInt64) -> UInt64:
    if (b & 0x7ff0000000000000) == 0x7ff0000000000000 and (b & 0x000fffffffffffff) != 0:
        return 0x7ff8000000000000
    return b


def c32(b: UInt32) -> UInt64:
    if (b & 0x7f800000) == 0x7f800000 and (b & 0x007fffff) != 0:
        return 0x7fc00000
    return UInt64(b)


def mix(h: UInt64, v: UInt64) -> UInt64:
    return (h ^ v) * P


def b64(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def b32(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def hx(v: UInt64) -> String:
    return hex(v, prefix="")


def main() raises:
    var args = argv()
    var only = String("")
    if len(args) > 1:
        only = String(args[1])
    var EDGES = make_edges()
    var EDGES32 = make_edges32()
    var LDN = make_ldn()
""" % (N, ", ".join(hex(e) for e in EDGES), ", ".join(hex(e) for e in EDGES32), ", ".join(map(str, LDN))))
    # NE not power of 2: SIMD width must be power of 2 -> handled by padding below
    for kind, name in specs:
        o.append(emit_mojo(kind, name))
    return "\n".join(o)

def emit_mojo(kind, name):
    d = NDIM[kind]; f32 = kind in ("uf", "sincosf", "bf", "tf", "ldf", "frf")
    ns = (NSF if f32 else NS)[d]
    E = "EDGES32" if f32 else "EDGES"
    ty = "Float32" if f32 else "Float64"
    cv = "c32" if f32 else "c64"
    bb = "b32" if f32 else "b64"
    total_edge = ns ** d
    s = []
    s.append("    if only == \"\" or only == \"%s\":" % name)
    s.append("        var full = only != \"\"")
    s.append("        var h = FNV")
    s.append("        var st: UInt64 = 12345")
    s.append("        var cnt = 0")
    s.append("        for i in range(%d + N):" % total_edge)
    s.append("            var em = i < %d" % total_edge)
    na = d - (1 if kind in ("ld", "ldf") else 0)
    if na >= 2: s.append("            var j = i")
    s.append("            var md = i % 4")
    if na >= 2: s.append("            var md2 = (i // 4) % 4")
    if na >= 3: s.append("            var md3 = (i // 16) % 4")
    if kind in ("ld", "ldf"):
        s.append("            var n: Int")
        s.append("            if em:")
        s.append("                n = LDN[(i // %d) %% %d]" % (ns, len(LDN)))
        s.append("            else:")
        s.append("                n = Int(nxt(st) % 4400) - 2200")
    names = []
    for k in range(d):
        if kind in ("ld", "ldf") and k == 1:
            names.append("n")
            continue
        mdk = ["md", "md2", "md3"][k]
        s.append("            var a%d: %s" % (k, ty))
        s.append("            if em:")
        if f32:
            s.append("                a%d = bitcast[DType.float32](%s[(%s) %% %d])" % (k, E, ("j" if na >= 2 else "i"), ns))
        else:
            s.append("                a%d = bitcast[DType.float64](%s[(%s) %% %d])" % (k, E, ("j" if na >= 2 else "i"), ns))
        if k < na - 1: s.append("                j = j // %d" % ns)
        s.append("            else:")
        s.append("                a%d = %s(st, %s)" % (k, "gen32" if f32 else "gen", mdk))
        names.append("a%d" % k)
    call = ", ".join(names)
    def inp(a):
        if a == "n": return "hx(UInt64(UInt32(Int32(n) .cast[DType.uint32]())))" if False else "hx(UInt64(n.cast[DType.uint32]()))" if False else "hx(UInt64(UInt32(n & 0xFFFFFFFF)))"
        return "hx(UInt64(%s(%s)))" % (bb, a)
    if kind in ("u", "uf", "b", "bf", "t", "tf", "ld", "ldf"):
        s.append("            var r = %s(%s)" % (name, call))
        s.append("            var rb = %s(%s(r))" % (cv, bb))
        s.append("            h = mix(h, rb)")
        s.append("            if full:")
        s.append("                print(%s, hx(rb))" % ", ".join(inp(a) for a in names))
    elif kind in ("sincos", "sincosf"):
        s.append("            var r = %s(%s)" % (name, call))
        s.append("            var rb0 = %s(%s(r[0]))" % (cv, bb))
        s.append("            var rb1 = %s(%s(r[1]))" % (cv, bb))
        s.append("            h = mix(mix(h, rb0), rb1)")
        s.append("            if full:")
        s.append("                print(%s, hx(rb0), hx(rb1))" % inp("a0"))
    elif kind in ("fr", "frf"):
        s.append("            var r = %s(%s)" % (name, call))
        s.append("            var rb0 = %s(%s(r[0]))" % (cv, bb))
        s.append("            var rb1 = UInt64(UInt32(r[1] & 0xFFFFFFFF))")
        s.append("            h = mix(mix(h, rb0), rb1)")
        s.append("            if full:")
        s.append("                print(%s, hx(rb0), hx(rb1))" % inp("a0"))
    s.append("            cnt += 1")
    s.append("        if not full:")
    s.append("            print(\"%s\", hex(h, prefix=\"\"), cnt)" % name)
    return "\n".join(s)

open("rs/src/main.rs", "w").write(rust().replace("fn main()", RUSTTAIL + "fn main()", 1))
open("run.mojo", "w").write(mojo())
