# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/system_material/params.rs, crates/rune-el/src/runtime_pods/system_material.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the system material PODs in the same text format as `golden_rust.rs`
(floats as hex bits).

Run: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_el/golden/system_material/golden.mojo`.
"""
from std.math import nan, inf
from std.memory import bitcast

from rune_core.color import Color
from rune_motion.props import NodeId
from rune_el.system_material.mod import SystemMaterial, MAX_NATIVE_MATERIALS
from rune_el.system_material.params import (
    MaterialParams,
    MacVisualEffectMaterial,
    FadeMaskKey,
    visual_effect_config,
)
from rune_el.runtime_pods.system_material import (
    MaterialDraw,
    WAYLAND_BLUR_MIN_OPACITY,
    clamp_max_native_materials,
    clamp_radius,
    fallback_fill,
    fallback_notice,
)


def hexn(v: UInt64, width: Int) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 4 * (width - 1)
    while shift >= 0:
        var d = Int((v >> UInt64(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def fb(v: Float32) -> String:
    return hexn(UInt64(bitcast[DType.uint32](v)), 8)


def fd(v: Float64) -> String:
    return hexn(bitcast[DType.uint64](v), 16)


def cl(c: Color) -> String:
    return fb(c.r) + "," + fb(c.g) + "," + fb(c.b) + "," + fb(c.a)


def opt_f(v: Optional[Float32]) -> String:
    if Bool(v):
        return fb(v.value())
    return "-"


def opt_pair(v: Optional[Float32], w: Optional[Float32]) -> String:
    return fb(v.value()) + "," + fb(w.value())


def opt_color(v: Optional[Color]) -> String:
    if Bool(v):
        return cl(v.value())
    return "-"


def opt_mac(v: Optional[MacVisualEffectMaterial]) -> String:
    if Bool(v):
        return String(v.value().to_raw())
    return "-"


def mat_name(m: SystemMaterial) -> String:
    if m == SystemMaterial.glass():
        return "glass"
    if m == SystemMaterial.popover():
        return "popover"
    if m == SystemMaterial.sidebar():
        return "sidebar"
    if m == SystemMaterial.backdrop():
        return "backdrop"
    return "other"


def dump(p: MaterialParams) -> String:
    var fx = p.get_fade_x()
    var fy = p.get_fade_y()
    var fx_s = String("-")
    if Bool(fx):
        fx_s = fb(fx.value().a) + "," + fb(fx.value().b)
    var fy_s = String("-")
    if Bool(fy):
        fy_s = fb(fy.value().a) + "," + fb(fy.value().b)
    return (
        "tint=" + opt_color(p.get_tint())
        + " tint_opacity=" + opt_f(p.get_tint_opacity())
        + " lum=" + opt_f(p.get_luminosity_opacity())
        + " sat=" + opt_f(p.get_saturation())
        + " mac=" + opt_mac(p.get_macos_material())
        + " fx=" + fx_s
        + " fy=" + fy_s
        + " blur=" + opt_f(p.get_blur())
        + " bright=" + opt_f(p.get_brightness())
        + " lift=" + opt_f(p.get_lift())
        + " hl=" + opt_f(p.get_highlights())
        + " sh=" + opt_f(p.get_shadows())
    )


def set_name(i: Int) -> String:
    if i == 0:
        return "none"
    if i == 1:
        return "mac_hud"
    if i == 2:
        return "fade"
    if i == 3:
        return "fade_full"
    if i == 4:
        return "fade_nan"
    if i == 5:
        return "fade_neg"
    if i == 6:
        return "scalars"
    if i == 7:
        return "clear"
    return "signed"


def make_set(i: Int) -> MaterialParams:
    if i == 0:
        return MaterialParams()
    if i == 1:
        return MaterialParams().macos_material(MacVisualEffectMaterial.hud_window())
    if i == 2:
        return MaterialParams().fade_x(1.0, 0.0).fade_y(0.5, 0.5)
    if i == 3:
        return MaterialParams().fade_x(1.0, 1.0)
    if i == 4:
        return MaterialParams().fade_x(nan[DType.float32](), 0.5)
    if i == 5:
        return MaterialParams().fade_x(-0.0, 2.0).fade_y(0.25, -3.0)
    if i == 6:
        return (
            MaterialParams()
            .tint(Color(0.1, 0.2, 0.4, 1.0))
            .tint_opacity(1.5)
            .luminosity_opacity(0.7)
            .saturation(9.0)
            .blur(200.0)
            .brightness(-1.0)
            .lift(-2.0)
            .highlights(0.5)
            .shadows(inf[DType.float32]())
        )
    if i == 7:
        return MaterialParams().blur(3.0).blur(nan[DType.float32]()).saturation(0.0)
    return (
        MaterialParams()
        .lift(0.25)
        .brightness(4.5)
        .shadows(0.0)
        .highlights(-inf[DType.float32]())
    )


def main() raises:
    print("max_native " + String(MAX_NATIVE_MATERIALS))
    var caps: List[Int] = [0, 1, 4, 64, 65, 1000]
    for n in caps:
        print("cap " + String(n) + " " + String(clamp_max_native_materials(n)))
    print("wayland_min " + fb(WAYLAND_BLUR_MIN_OPACITY))

    var mats: List[SystemMaterial] = [
        SystemMaterial.glass(),
        SystemMaterial.popover(),
        SystemMaterial.sidebar(),
        SystemMaterial.backdrop(),
    ]
    for i in range(9):
        var p = make_set(i)
        var name = set_name(i)
        print("params " + name + " " + dump(p))
        var key = p.fade_mask_key()
        var key_s = String("-")
        if Bool(key):
            var k = key.value()
            key_s = (
                String(Int(k.left)) + "," + String(Int(k.right)) + ","
                + String(Int(k.top)) + "," + String(Int(k.bottom))
            )
        print("fadekey " + name + " " + key_s)
        for m in mats:
            var t = visual_effect_config(m, p)
            print(
                "vec " + mat_name(m) + " " + name + " "
                + String(t[0]) + "," + String(t[1]) + "," + String(t[2])
            )

    print("notice " + fallback_notice(1, 3, 2))
    print("notice " + fallback_notice(2, 5, 4))

    print("fill_a " + cl(fallback_fill(Color(0.5, 0.25, 0.125, 0.5), False)))
    print("fill_dark " + cl(fallback_fill(Color(0.0, 0.0, 0.0, 0.0), True)))
    print("fill_light " + cl(fallback_fill(Color(0.0, 0.0, 0.0, 0.0), False)))

    print("radius " + fb(clamp_radius(SIMD[DType.float32, 4](1.0, 5.0, 2.0, 3.0), 20.0, 10.0)))
    print("radius " + fb(clamp_radius(SIMD[DType.float32, 4](30.0, 0.0, 0.0, 0.0), 40.0, 60.0)))
    print("radius " + fb(clamp_radius(SIMD[DType.float32, 4](-4.0, -1.0, 0.0, 0.0), 10.0, 10.0)))

    var d = MaterialDraw(
        NodeId(7),
        SystemMaterial.backdrop(),
        SIMD[DType.float32, 4](10.0, 20.0, 300.0, 40.0),
        12.0,
        True,
        0.5,
        MaterialParams().blur(8.0),
    )
    var rect_s = String("")
    for i in range(4):
        if i > 0:
            rect_s += ","
        rect_s += fb(d.rect[i])
    var cont_s = String("false")
    if d.continuous:
        cont_s = "true"
    print(
        "draw id=" + String(Int(d.id.v)) + " mat=" + mat_name(d.material)
        + " rect=" + rect_s + " radius=" + fb(d.radius) + " cont=" + cont_s
        + " op=" + fb(d.opacity) + " params=" + dump(d.params)
    )
    var scales: List[Float32] = [2.0, 0.0]
    for scale in scales:
        var pts = d.points(scale)
        var rs = String("")
        for i in range(4):
            if i > 0:
                rs += ","
            rs += fd(pts[0][i])
        print("points " + fb(scale) + " " + rs + " " + fd(pts[1]))
