# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bodymovin value helpers from parse.rs that need neither LowerCtx nor LottieLimits.

Ported here (78.6): JsonObj accessors (`obj_get`, `obj_has`, `field_*`, `val_f32`, `val_f64`),
`field_obj`, `srgb_array_to_color`, `parse_vec2`.

Deferred inside 78.6 (not ported): `parse_bounded_json` and `parse_bezier_path` need LottieLimits
and LowerCtx (78.7 types); `parse_hex_color` needs rune_core hex parsing (not in the Mojo port yet);
`combine_pair_tracks` (compose.rs) needs LowerCtx and LottieError; `estimate_nodes_bytes` (retained.rs)
needs scene (78.4) and item/style (78.3); `parse_manifest` and `ZipEntries` need DotLottieLimits and
deflate (78.7, 78.9); `parse_lottie_slice` needs the whole lower pipeline (78.8 to 78.11).

Deviations: `JsonObj` (a Rust `[(String, Value)]` slice) is a `Value` of kind Object, whose
`get` is last-match-wins like `obj_get`. Rust `Option<&T>` returns are `Optional[T]` copies.
`field_array` returns a copy of the element list (`List[Value]`), not a borrowed slice.
`field_i64` truncates a float toward zero (Rust `as i64` saturates; JSON floats are finite here).
"""

from std.math import isfinite

from rune_core.color import Color, parse_hex
from rune_json.value import Value
from rune_motion.value import srgb_decode

comptime Vec2F = SIMD[DType.float32, 2]


def val_f64(v: Value) -> Optional[Float64]:
    """Finite JSON number as Float64 (`val_f64` in parse.rs)."""
    var n = v.as_f64()
    if not n:
        return None
    var x = n.value()
    if isfinite(x):
        return Optional[Float64](x)
    return None


def val_f32(v: Value) -> Optional[Float32]:
    """Finite JSON number rounded to Float32 (`val_f32` in parse.rs)."""
    var n = v.as_f64()
    if not n:
        return None
    var x = Float32(n.value())
    if isfinite(x):
        return Optional[Float32](x)
    return None


def obj_get(obj: Value, key: String) -> Optional[Value]:
    """Member `key` of a JSON object; the last matching key wins."""
    return obj.get(key)


def obj_has(obj: Value, key: String) -> Bool:
    """True if the object has at least one member named `key`."""
    var found = obj.get(key)
    return Bool(found)


def field_f64(obj: Value, key: String) -> Optional[Float64]:
    var v = obj.get(key)
    if not v:
        return None
    return val_f64(v.value())


def field_f32(obj: Value, key: String) -> Optional[Float32]:
    var v = obj.get(key)
    if not v:
        return None
    return val_f32(v.value())


def field_i64(obj: Value, key: String) -> Optional[Int64]:
    var v = obj.get(key)
    if not v:
        return None
    var val = v.value().copy()
    var i = val.as_i64()
    if i:
        return i
    var f = val.as_f64()
    if f:
        return Optional[Int64](Int64(f.value()))
    return None


def field_str(obj: Value, key: String) -> Optional[String]:
    var v = obj.get(key)
    if not v:
        return None
    return v.value().as_str()


def field_bool(obj: Value, key: String) -> Bool:
    """Bool member, or a number that is not zero; anything else (or a missing key) is false."""
    var v = obj.get(key)
    if not v:
        return False
    var val = v.value().copy()
    var b = val.as_bool()
    if b:
        return b.value()
    var i = val.as_i64()
    if i:
        return i.value() != 0
    return False


def field_array(obj: Value, key: String) -> Optional[List[Value]]:
    var v = obj.get(key)
    if not v:
        return None
    var val = v.value().copy()
    if val.is_array():
        return Optional[List[Value]](val.items.copy())
    return None


def field_obj(obj: Value, key: String) -> Optional[Value]:
    var v = obj.get(key)
    if not v:
        return None
    var val = v.value().copy()
    if val.is_object():
        return Optional[Value](val.copy())
    return None


def _at_f32(arr: List[Value], idx: Int) -> Optional[Float32]:
    if idx >= len(arr):
        return None
    return val_f32(arr[idx])


def srgb_array_to_color(arr: List[Value]) -> Optional[Color]:
    """Lottie sRGB array `[r, g, b]` or `[r, g, b, a]` to linear sRGB Color.
    Accepts `0.0..=1.0` and legacy `0..=255` exports (max channel above 1.0 scales by 255)."""
    var r_o = _at_f32(arr, 0)
    var g_o = _at_f32(arr, 1)
    var b_o = _at_f32(arr, 2)
    if not r_o or not g_o or not b_o:
        return None
    var r = r_o.value()
    var g = g_o.value()
    var b = b_o.value()
    var a_o = _at_f32(arr, 3)
    var a = a_o.value() if a_o else Float32(1.0)
    var max_rgb = max(max(r, g), b)
    var nr: Float32
    var ng: Float32
    var nb: Float32
    var na: Float32
    if max_rgb > 1.0:
        nr = clamp01(r / 255.0)
        ng = clamp01(g / 255.0)
        nb = clamp01(b / 255.0)
        na = clamp01(a / 255.0) if a > 1.0 else clamp01(a)
    else:
        nr = clamp01(r)
        ng = clamp01(g)
        nb = clamp01(b)
        na = clamp01(a)
    return Optional[Color](Color(srgb_decode(nr), srgb_decode(ng), srgb_decode(nb), na))


def parse_hex_color(s: String) -> Optional[Color]:
    """`#RGB`, `#RRGGBB` or `#RRGGBBAA` (surrounding whitespace trimmed) to linear sRGB Color."""
    return parse_hex(String(s.strip()))


def clamp01(x: Float32) -> Float32:
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def parse_vec2(v: Value) -> Optional[Vec2F]:
    """`[x, y, ...]` to a 2-vector; both leading entries must be finite numbers."""
    if not v.is_array():
        return None
    var x_o = _at_f32(v.items, 0)
    var y_o = _at_f32(v.items, 1)
    if not x_o or not y_o:
        return None
    return Optional[Vec2F](Vec2F(x_o.value(), y_o.value()))
