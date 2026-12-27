# Golden dump matching scratchpad/core/src/main.rs (Rust rune-core). Not a unit test.
from std.memory import bitcast
from std.math import nan
from rune_core.color import *
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_core.color_matrix import ColorMatrix
from rune_core.blend_mode import BlendMode
from rune_core.gradient import Gradient


def hx(x: Float32) -> String:
    var b = bitcast[DType.uint32](x)
    var s = String("")
    var digits = "0123456789abcdef".as_bytes()
    for i in range(8):
        s += chr(Int(digits[Int((b >> UInt32(28 - 4 * i)) & 0xF)]))
    return s


def p(name: String, v: List[Float32]):
    var s = name
    for i in range(len(v)):
        s += " " + hx(v[i])
    print(s)


def p4(name: String, v: V4):
    p(name, [v[0], v[1], v[2], v[3]])


def pc(name: String, c: Color):
    p(name, [c.r, c.g, c.b, c.a])


def main():
    for i in range(257):
        var x = Float32(i) / 256.0
        p("srgb_dec", [x, srgb_decode(x)])
        p("srgb_enc", [x, srgb_encode(x)])
    var ls: List[Float32] = [0.05, 0.2, 0.5, 0.65, 0.8, 0.95]
    var cs: List[Float32] = [0.0, 0.05, 0.15, 0.3, 0.45]
    for li in range(6):
        for ci in range(5):
            for hi in range(24):
                var l = ls[li]
                var c = cs[ci]
                var h = Float32(hi) * 15.0
                var n = String(li) + "_" + String(ci) + "_" + String(hi)
                pc("oklch " + n, oklch(l, c, h))
                pc("mapped " + n, oklch_mapped(l, c, h))
                pc("wide " + n, oklch_wide(l, c, h))
                pc("p3map " + n, oklch_wide(l, c, h).map_gamut_p3())
                pc("srgbmap " + n, oklch_wide(l, c, h).map_gamut_srgb())
                var lab = oklch_wide(l, c, h).to_oklab()
                p4("tolab " + n, lab)
    for ri in range(5):
        for gi in range(5):
            for bi in range(5):
                var r = Float32(ri) / 4.0
                var g = Float32(gi) / 4.0
                var b = Float32(bi) / 4.0
                var nm = String(ri) + "_" + String(gi) + "_" + String(bi)
                var c = Color.p3a(r, g, b, 0.7)
                pc("p3a " + nm, c)
                p4("top3 " + nm, c.to_p3())
                p4("premul_srgb " + nm, c.premul_srgb(0.8))
                pc("bright " + nm, c.brightness(1.3))
                pc("mixp " + nm, c.mix_premul(Color.srgba(0x3B63FB80), 0.37))
                print("hex " + nm + " " + Color(srgb_decode(r), srgb_decode(g), srgb_decode(b), 0.7).hex())
    var grad = Gradient.linear_deg(
        37.0, [0.0, 0.4, 1.0], [Color.srgb(0xFF0000), Color.srgba(0x00FF0080), Color.srgb(0x0000FF)]
    )
    for i in range(41):
        var t = Float32(i) / 40.0
        p4("gs " + String(i), grad.sample(t, False))
        p4("gss " + String(i), grad.sample(t, True))
        p4("gb " + String(i), grad.sample_box(t * 120.0, t * 50.0, V4(10.0, 5.0, 100.0, 40.0), True))
    var samples: List[Color] = [Color.srgb(0x3B63FB), Color.srgba(0xFF880080), Color.p3(1.0, 0.0, 0.0), Color.srgb(0x808080)]
    var names: List[String] = ["bright", "contrast", "sat", "gray", "sepia", "inv", "hue", "opac", "chain"]
    var mats = List[ColorMatrix]()
    mats.append(ColorMatrix.brightness(1.4))
    mats.append(ColorMatrix.contrast(1.7))
    mats.append(ColorMatrix.saturate(1.6))
    mats.append(ColorMatrix.grayscale(0.6))
    mats.append(ColorMatrix.sepia(0.8))
    mats.append(ColorMatrix.invert(0.3))
    mats.append(ColorMatrix.hue_rotate_deg(73.0))
    mats.append(ColorMatrix.opacity(0.4))
    mats.append(ColorMatrix.saturate(1.5).then(ColorMatrix.contrast(1.1)).then(ColorMatrix.hue_rotate(0.7)))
    for k in range(len(mats)):
        p("mat " + names[k], mats[k].to_array())
        for i in range(len(samples)):
            pc("matapply " + names[k] + " " + String(i), mats[k].apply(samples[i]))
            p4("matpremul " + names[k] + " " + String(i), mats[k].apply_premul(samples[i].premul(0.9), False))
    var all = BlendMode.all()
    for k in range(len(all)):
        var m = all[k]
        p4("blend_f32 " + m.name(), m.blend_premul_f32(V4(0.4, 0.2, 0.1, 0.5), V4(0.2, 0.4, 0.6, 0.8)))
        p4("blend_unorm " + m.name(), m.blend_premul_unorm(V4(1.3, 0.2, nan[DType.float32](), 0.5), V4(0.2, 0.4, 0.6, 0.8)))
        var px = SIMD[DType.uint8, 4](64, 128, 192, 200)
        m.blend_bgra_u8(px, V4(0.3, 0.6, 0.2, 0.7))
        print("blend_u8 " + m.name() + " [" + String(px[0]) + ", " + String(px[1]) + ", " + String(px[2]) + ", " + String(px[3]) + "]")
