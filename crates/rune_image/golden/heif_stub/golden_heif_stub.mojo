# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/heif_stub/rust_driver for heif/stub.rs and icc/math.rs (step 73.7).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/heif_stub/golden_heif_stub.mojo
Floats are printed as raw bit patterns (f64 16 hex digits, f32 8 hex digits), matching Rust
`to_bits()`. Optional `None` prints `none`. Diff the two outputs; the golden diff must be empty.
"""

from std.memory import bitcast

from rune_image.heif.stub import (
    HeifError,
    heif_available,
    heif_error_text,
    heif_release,
    heif_to_image_error,
    rgba_with_limits,
)
from rune_image.icc.math import (
    Mat3,
    Mat3f,
    Vec3,
    Vec4f,
    bradford_adapt,
    colorants_to_xyz_d50,
    d50_xyz,
    display_p3_to_xyz_d50,
    eval_clut_1d,
    eval_clut_3d,
    eval_clut_4d,
    lab_to_xyz_d50,
    mat3_det,
    mat3_inv,
    mat3_rows,
    mat3_to_f32,
    rgb_to_xyz_d50,
    srgb_to_xyz_d50,
    xy_to_xyz,
    xyz_d50_to_display_p3,
    xyz_d50_to_lab,
    xyz_d50_to_srgb,
)
from rune_image.limits import ImageLimits


def hex_of(u: UInt64, digits: Int) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(digits):
        var shift = 4 * (digits - 1 - k)
        o += String(h[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def b64(x: Float64) -> String:
    return hex_of(bitcast[DType.uint64](x), 16)


def b32(x: Float32) -> String:
    return hex_of(UInt64(bitcast[DType.uint32](x)), 8)


def join_sp(parts: List[String]) -> String:
    var o = String("")
    for i in range(len(parts)):
        if i > 0:
            o += " "
        o += parts[i]
    return o


def m3(m: Mat3) -> String:
    var parts = List[String]()
    for r in range(3):
        for c in range(3):
            parts.append(b64(m.at(r, c)))
    return join_sp(parts)


def m3f(m: Mat3f) -> String:
    var parts = List[String]()
    for r in range(3):
        for c in range(3):
            parts.append(b32(m.at(r, c)))
    return join_sp(parts)


def v3(v: Vec3) -> String:
    return join_sp([b64(v[0]), b64(v[1]), b64(v[2])])


def v3f(v: Vec4f) -> String:
    return join_sp([b32(v[0]), b32(v[1]), b32(v[2])])


def om(o: Optional[Mat3]) -> String:
    if not o:
        return "none"
    return m3(o.value())


def ov(o: Optional[Vec3]) -> String:
    if not o:
        return "none"
    return v3(o.value())


def clut(n: Int) -> List[Float32]:
    var out = List[Float32]()
    for i in range(n):
        out.append(Float32(i) * Float32(0.37) - Float32(1.1))
    return out^


def main() raises:
    print("heif_available " + ("true" if heif_available() else "false"))
    print("heif_release " + ("true" if heif_release() else "false"))
    var errs = List[HeifError]()
    errs.append(HeifError.FeatureDisabled())
    errs.append(HeifError.CodecUnavailable("no libheif"))
    errs.append(HeifError.OverBudget(UInt32(0), UInt32(0)))
    errs.append(HeifError.OverBudget(UInt32(3), UInt32(4)))
    errs.append(HeifError.InvalidInput("bad box"))
    errs.append(HeifError.DecodeFailed("no plugin"))
    for i in range(len(errs)):
        print("display " + heif_error_text(errs[i]))
        print("image_error " + heif_to_image_error(errs[i]).message)

    var data = List[UInt8]()
    data.append(UInt8(1))
    data.append(UInt8(2))
    data.append(UInt8(3))
    var limits = ImageLimits(
        8192, 8192 * 8192, 256 * 1024 * 1024, 0, False, 0, False, 0, False, 0, False, 0, False, False, False
    )
    try:
        _ = rgba_with_limits(data, limits)
        print("rgba ok")
    except e:
        print("rgba err " + heif_error_text(e))

    # icc/math.rs
    print("d50 " + v3(d50_xyz()))
    print("xy_to_xyz_d65 " + ov(xy_to_xyz(0.3127, 0.3290)))
    print("xy_to_xyz_zero_y " + ov(xy_to_xyz(0.5, 0.0)))
    print("srgb_to_xyz_d50 " + m3(srgb_to_xyz_d50()))
    print("xyz_d50_to_srgb " + m3(xyz_d50_to_srgb()))
    print("display_p3_to_xyz_d50 " + m3(display_p3_to_xyz_d50()))
    print("xyz_d50_to_display_p3 " + m3(xyz_d50_to_display_p3()))
    var inv_in = mat3_rows(Vec3(2.0, 1.0, 0.0, 0.0), Vec3(1.0, 3.0, 1.0, 0.0), Vec3(0.0, 1.0, 4.0, 0.0))
    print("mat3_det " + b64(mat3_det(inv_in)))
    print("mat3_inv " + om(mat3_inv(inv_in)))
    var singular = mat3_rows(Vec3(1.0, 2.0, 3.0, 0.0), Vec3(2.0, 4.0, 6.0, 0.0), Vec3(0.0, 0.0, 1.0, 0.0))
    print("mat3_inv_singular " + om(mat3_inv(singular)))
    var d50 = d50_xyz()
    print(
        "bradford_adapt_d65_d50 "
        + om(bradford_adapt(xy_to_xyz(0.3127, 0.3290).value(), d50))
    )
    print(
        "rgb_to_xyz_d50_srgb "
        + om(rgb_to_xyz_d50((0.64, 0.33), (0.30, 0.60), (0.15, 0.06), (0.3127, 0.3290)))
    )
    print(
        "rgb_to_xyz_d50_bad "
        + om(rgb_to_xyz_d50((0.64, 0.33), (0.30, 0.60), (0.15, 0.06), (0.3127, 0.0)))
    )
    # Legacy v2 colorants (unadapted, summing to wtpt D65) and compliant D50 colorants.
    var legacy_wtpt = Vec3(0.9505, 1.0, 1.0890, 0.0)
    print(
        "colorants_legacy "
        + om(
            colorants_to_xyz_d50(
                Vec3(0.4124, 0.2126, 0.0193, 0.0),
                Vec3(0.3576, 0.7152, 0.1192, 0.0),
                Vec3(0.1805, 0.0722, 0.9505, 0.0),
                Optional[Vec3](legacy_wtpt),
                Optional[Mat3](),
            )
        )
    )
    print(
        "colorants_d50 "
        + om(
            colorants_to_xyz_d50(
                Vec3(0.4361, 0.2225, 0.0139, 0.0),
                Vec3(0.3851, 0.7169, 0.0971, 0.0),
                Vec3(0.1431, 0.0606, 0.7141, 0.0),
                Optional[Vec3](d50),
                Optional[Mat3](),
            )
        )
    )
    print(
        "colorants_chad "
        + om(
            colorants_to_xyz_d50(
                Vec3(0.4124, 0.2126, 0.0193, 0.0),
                Vec3(0.3576, 0.7152, 0.1192, 0.0),
                Vec3(0.1805, 0.0722, 0.9505, 0.0),
                Optional[Vec3](legacy_wtpt),
                Optional[Mat3](bradford_adapt(legacy_wtpt, d50).value()),
            )
        )
    )
    var zero = Vec3(0.0, 0.0, 0.0, 0.0)
    print("colorants_none " + om(colorants_to_xyz_d50(zero, zero, zero, Optional[Vec3](), Optional[Mat3]())))
    print("lab_to_xyz_d50 " + v3f(lab_to_xyz_d50(Vec4f(50.0, 20.0, -30.0, 0.0))))
    print("xyz_d50_to_lab " + v3f(xyz_d50_to_lab(Vec4f(0.5, 0.4, 0.3, 0.0))))
    print("xyz_d50_to_lab_low " + v3f(xyz_d50_to_lab(Vec4f(0.001, 0.002, 0.003, 0.0))))
    print("mat3_to_f32 " + m3f(mat3_to_f32(srgb_to_xyz_d50())))

    var c3 = clut(3 * 3 * 3 * 3)
    var inputs3 = List[Vec4f]()
    inputs3.append(Vec4f(0.0, 0.0, 0.0, 0.0))
    inputs3.append(Vec4f(0.25, 0.6, 0.9, 0.0))
    inputs3.append(Vec4f(1.0, 1.0, 1.0, 0.0))
    inputs3.append(Vec4f(0.7, 0.1, 0.45, 0.0))
    for i in range(len(inputs3)):
        print("eval_clut_3d " + v3f(eval_clut_3d(c3, (3, 3, 3), inputs3[i])))
    var c4 = clut(2 * 3 * 2 * 4 * 3)
    var inputs4 = List[Vec4f]()
    inputs4.append(Vec4f(0.0, 0.0, 0.0, 0.0))
    inputs4.append(Vec4f(0.3, 0.8, 0.5, 0.2))
    inputs4.append(Vec4f(1.0, 0.5, 0.0, 1.0))
    for i in range(len(inputs4)):
        print("eval_clut_4d " + v3f(eval_clut_4d(c4, (2, 3, 2, 4), inputs4[i])))
    var c1 = clut(5 * 3)
    var xs = List[Float32]()
    xs.append(Float32(0.0))
    xs.append(Float32(0.33))
    xs.append(Float32(0.5))
    xs.append(Float32(1.0))
    for i in range(len(xs)):
        print("eval_clut_1d " + v3f(eval_clut_1d(c1, 5, xs[i])))
