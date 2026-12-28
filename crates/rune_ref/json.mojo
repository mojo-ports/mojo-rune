# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/json.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# JSON encoders and decoders for rune-ref report and replay types, with the same field order,
# shortest f32 formatting (serde_json `-6..=12` fixed range), duplicate-key rejection, positional
# array decoding and wire layout.
#
# Deviations: the Rust `JsonSink` streaming API is replaced by `String` output (`to_string` /
# `to_string_pretty`); the caller writes the text. Decoding goes through `rune_json`'s `Value`
# tree (the parser rejects duplicate keys) instead of a borrowed `Node`.

from std.math import isfinite
from std.memory import bitcast

from rune_json.cursor import node_to_value
from rune_json.encode import write_escaped_str
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from rune_ref.blame.mod import (
    PixelAttribution,
    PixelContribution,
    UnsupportedHit,
    UnsupportedReason,
)
from rune_ref.compare import Difference, PixelBlame
from rune_ref.lib import Atlas, Primitive, Scene


# ---------------------------------------------------------------------------------------------
# Writer
# ---------------------------------------------------------------------------------------------


def _f32_shortest(abs_value: Float32) -> Tuple[List[UInt8], Int]:
    """Shortest round-trip decimal digits of a finite positive f32 and its scientific exponent e
    (value = d0.d1d2... * 10^e; no leading or trailing zeros in the digits)."""
    var rb = List[UInt8](String(abs_value).as_bytes())
    var digits = List[UInt8]()
    var point = -1
    var exp = 0
    var i = 0
    while i < len(rb):
        var c = rb[i]
        if c == 46:
            point = len(digits)
        elif c == 101 or c == 69:
            var j = i + 1
            var eneg = False
            if j < len(rb) and (rb[j] == 43 or rb[j] == 45):
                eneg = rb[j] == 45
                j += 1
            while j < len(rb):
                exp = exp * 10 + Int(rb[j]) - 48
                j += 1
            if eneg:
                exp = -exp
            break
        else:
            digits.append(c)
        i += 1
    if point < 0:
        point = len(digits)
    point += exp
    var lead = 0
    while lead < len(digits) - 1 and digits[lead] == 48:
        lead += 1
        point -= 1
    var ds = List[UInt8]()
    for k in range(lead, len(digits)):
        ds.append(digits[k])
    while len(ds) > 1 and ds[len(ds) - 1] == 48:
        _ = ds.pop()
    return (ds^, point - 1)


def f32_text(value: Float32) -> String:
    """Rust `serde_json` f32 text: fixed notation for -6 <= exp <= 12, `e+`/`e-` outside."""
    if value == 0.0:
        return "-0.0" if (bitcast[DType.uint32](value) >> 31) != 0 else "0.0"
    var neg = value < 0.0
    var abs_value = -value if neg else value
    var parts = _f32_shortest(abs_value)
    var ds = parts[0].copy()
    var e = parts[1]
    var text = String("-") if neg else String()
    if e < -6 or e > 12:
        text += String(unsafe_from_utf8=ds[0:1])
        if len(ds) > 1:
            text += "."
            text += String(unsafe_from_utf8=ds[1:])
        text += "e"
        if e > 0:
            text += "+"
        text += String(e)
        return text
    if e < 0:
        text += "0."
        for _ in range(-e - 1):
            text += "0"
        text += String(unsafe_from_utf8=ds)
        return text
    var int_digits = e + 1
    if len(ds) <= int_digits:
        text += String(unsafe_from_utf8=ds)
        for _ in range(int_digits - len(ds)):
            text += "0"
        text += ".0"
        return text
    text += String(unsafe_from_utf8=ds[0:int_digits])
    text += "."
    text += String(unsafe_from_utf8=ds[int_digits:])
    return text


struct Enc(Movable):
    """Streaming writer with comma and indent bookkeeping (Rust `Writer` state machine)."""

    var out: String
    var pretty: Bool
    # Items written so far in each open container, innermost last.
    var counts: List[Int]
    # Whether each open container is an object.
    var objs: List[Bool]
    # True right after `key`, so the following value takes no separator.
    var after_key: Bool

    def __init__(out self, pretty: Bool):
        self.out = String()
        self.pretty = pretty
        self.counts = List[Int]()
        self.objs = List[Bool]()
        self.after_key = False

    def _indent(mut self):
        if self.pretty:
            self.out += "\n"
            for _ in range(len(self.counts)):
                self.out += "  "

    def _sep(mut self):
        if self.after_key:
            self.after_key = False
            return
        var n = len(self.counts)
        if n > 0:
            if self.counts[n - 1] > 0:
                self.out += ","
            self.counts[n - 1] += 1
            self._indent()

    def begin_object(mut self):
        self._sep()
        self.out += "{"
        self.counts.append(0)
        self.objs.append(True)

    def end_object(mut self):
        var n = self.counts.pop()
        _ = self.objs.pop()
        if n > 0:
            self._indent()
        self.out += "}"

    def begin_array(mut self):
        self._sep()
        self.out += "["
        self.counts.append(0)
        self.objs.append(False)

    def end_array(mut self):
        var n = self.counts.pop()
        _ = self.objs.pop()
        if n > 0:
            self._indent()
        self.out += "]"

    def key(mut self, name: String):
        self._sep()
        write_escaped_str(self.out, name)
        self.out += ": " if self.pretty else ":"
        self.after_key = True

    def uint(mut self, value: UInt64):
        self._sep()
        self.out += String(value)

    def boolean(mut self, value: Bool):
        self._sep()
        self.out += "true" if value else "false"

    def f32v(mut self, value: Float32) raises:
        if not isfinite(value):
            raise Error("cannot serialize non-finite float (NaN or infinity)")
        self._sep()
        self.out += f32_text(value)

    def text(mut self, value: String):
        self._sep()
        write_escaped_str(self.out, value)

    def f4(mut self, value: SIMD[DType.float32, 4]) raises:
        self.begin_array()
        for i in range(4):
            self.f32v(value[i])
        self.end_array()

    def f3(mut self, value: SIMD[DType.float32, 4]) raises:
        self.begin_array()
        for i in range(3):
            self.f32v(value[i])
        self.end_array()

    def rgba8(mut self, value: SIMD[DType.uint8, 4]):
        self.begin_array()
        for i in range(4):
            self.uint(UInt64(value[i]))
        self.end_array()


def _reason_name(reason: UnsupportedReason) -> String:
    if reason == UnsupportedReason.Image:
        return "image"
    if reason == UnsupportedReason.BackdropBlur:
        return "backdrop_blur"
    if reason == UnsupportedReason.LayerBlur:
        return "layer_blur"
    if reason == UnsupportedReason.CustomShader:
        return "custom_shader"
    if reason == UnsupportedReason.IsolatedLayer:
        return "isolated_layer"
    if reason == UnsupportedReason.TransformedLayer:
        return "transformed_layer"
    if reason == UnsupportedReason.ConicGradient:
        return "conic_gradient"
    if reason == UnsupportedReason.InvalidAtlas:
        return "invalid_atlas"
    if reason == UnsupportedReason.LayerDepthExceeded:
        return "layer_depth_exceeded"
    if reason == UnsupportedReason.UnbalancedLayer:
        return "unbalanced_layer"
    if reason == UnsupportedReason.NonFinitePrimitive:
        return "non_finite_primitive"
    return "unknown_kind"


def _enc_primitive(mut e: Enc, p: Primitive) raises:
    e.begin_object()
    e.key("node")
    e.uint(UInt64(p.node))
    e.key("source")
    e.text(p.source)
    e.key("rect")
    e.f4(p.rect)
    e.key("radii")
    e.f4(p.radii)
    e.key("fill")
    e.f4(p.fill)
    e.key("border")
    e.f4(p.border)
    e.key("params")
    e.f4(p.params)
    e.key("uv")
    e.f4(p.uv)
    e.key("clip")
    e.f4(p.clip)
    e.key("fade")
    e.f4(p.fade)
    if p.fade_origin:
        e.key("fade_origin")
        e.f4(p.fade_origin.value())
    if p.turn:
        e.key("turn")
        e.f3(p.turn.value())
    if p.clip_radii:
        e.key("clip_radii")
        e.f4(p.clip_radii.value())
    e.end_object()


def _enc_atlas(mut e: Enc, a: Atlas) raises:
    e.begin_object()
    e.key("width")
    e.uint(UInt64(a.width))
    e.key("height")
    e.uint(UInt64(a.height))
    e.key("data")
    e.begin_array()
    for b in a.data:
        e.uint(UInt64(b))
    e.end_array()
    e.end_object()


def _enc_scene(mut e: Enc, s: Scene) raises:
    e.begin_object()
    e.key("width")
    e.uint(UInt64(s.width))
    e.key("height")
    e.uint(UInt64(s.height))
    e.key("clear")
    e.f4(s.clear)
    e.key("primitives")
    e.begin_array()
    for p in s.primitives:
        _enc_primitive(e, p)
    e.end_array()
    e.key("atlas")
    _enc_atlas(e, s.atlas)
    e.end_object()


def _enc_unsupported_hit(mut e: Enc, h: UnsupportedHit) raises:
    e.begin_object()
    e.key("index")
    e.uint(UInt64(h.index))
    e.key("node")
    e.uint(UInt64(h.node))
    e.key("source")
    e.text(h.source)
    e.key("kind")
    e.uint(UInt64(h.kind))
    e.key("reason")
    e.text(_reason_name(h.reason))
    e.end_object()


def _enc_contribution(mut e: Enc, c: PixelContribution) raises:
    e.begin_object()
    e.key("index")
    e.uint(UInt64(c.index))
    e.key("node")
    e.uint(UInt64(c.node))
    e.key("source")
    e.text(c.source)
    e.key("kind")
    e.uint(UInt64(c.kind))
    e.key("premul_rgba")
    e.f4(c.premul_rgba)
    e.key("alpha")
    e.f32v(c.alpha)
    e.key("opaque")
    e.boolean(c.opaque)
    e.end_object()


def _enc_attribution(mut e: Enc, r: PixelAttribution) raises:
    e.begin_object()
    e.key("x")
    e.uint(UInt64(r.x))
    e.key("y")
    e.uint(UInt64(r.y))
    e.key("in_bounds")
    e.boolean(r.in_bounds)
    e.key("complete")
    e.boolean(r.complete)
    e.key("resolved_rgba")
    e.rgba8(r.resolved_rgba)
    e.key("last_contributor")
    if r.last_contributor:
        _enc_contribution(e, r.last_contributor.value())
    else:
        e._sep()
        e.out += "null"
    e.key("translucent_top")
    e.boolean(r.translucent_top)
    e.key("total_contributors")
    e.uint(UInt64(r.total_contributors))
    e.key("contributors")
    e.begin_array()
    for c in r.contributors:
        _enc_contribution(e, c)
    e.end_array()
    e.key("contributors_truncated")
    e.boolean(r.contributors_truncated)
    e.key("dropped_contributors")
    e.uint(UInt64(r.dropped_contributors))
    e.key("unsupported")
    e.begin_array()
    for h in r.unsupported:
        _enc_unsupported_hit(e, h)
    e.end_array()
    e.key("total_unsupported")
    e.uint(UInt64(r.total_unsupported))
    e.key("unsupported_truncated")
    e.boolean(r.unsupported_truncated)
    e.end_object()


def _enc_pixel_blame(mut e: Enc, b: PixelBlame) raises:
    e.begin_object()
    e.key("x")
    e.uint(UInt64(b.x))
    e.key("y")
    e.uint(UInt64(b.y))
    e.key("expected")
    e.rgba8(b.expected)
    e.key("actual")
    e.rgba8(b.actual)
    e.key("node")
    if b.node:
        e.uint(UInt64(b.node.value()))
    else:
        e._sep()
        e.out += "null"
    e.key("source")
    if b.source:
        e.text(b.source.value())
    else:
        e._sep()
        e.out += "null"
    e.end_object()


def _enc_difference(mut e: Enc, d: Difference) raises:
    e.begin_object()
    e.key("max_channel")
    e.uint(UInt64(d.max_channel))
    e.key("outlier_pixels")
    e.uint(UInt64(d.outlier_pixels))
    e.key("first")
    if d.first:
        _enc_pixel_blame(e, d.first.value())
    else:
        e._sep()
        e.out += "null"
    e.end_object()


def to_string(value: Atlas, pretty: Bool = False) raises -> String:
    """Compact (or two-space pretty) JSON for an `Atlas`."""
    var e = Enc(pretty)
    _enc_atlas(e, value)
    return e.out.copy()


def to_string(value: Primitive, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_primitive(e, value)
    return e.out.copy()


def to_string(value: Scene, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_scene(e, value)
    return e.out.copy()


def to_string(value: UnsupportedReason, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    e.text(_reason_name(value))
    return e.out.copy()


def to_string(value: UnsupportedHit, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_unsupported_hit(e, value)
    return e.out.copy()


def to_string(value: PixelContribution, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_contribution(e, value)
    return e.out.copy()


def to_string(value: PixelAttribution, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_attribution(e, value)
    return e.out.copy()


def to_string(value: PixelBlame, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_pixel_blame(e, value)
    return e.out.copy()


def to_string(value: Difference, pretty: Bool = False) raises -> String:
    var e = Enc(pretty)
    _enc_difference(e, value)
    return e.out.copy()


# ---------------------------------------------------------------------------------------------
# Decoder
# ---------------------------------------------------------------------------------------------


def _parse(text: String) raises -> Value:
    var opts = ParseOptions().with_reject_duplicate_keys(True)
    var tape = parse_with(List[UInt8](text.as_bytes()), opts)
    return node_to_value(tape, 0)


def _f32_of(v: Value) raises -> Float32:
    var x = v.as_f64()
    if not x:
        raise Error("expected finite f32 number")
    var narrowed = Float32(x.value())
    if not isfinite(narrowed):
        raise Error("f32 value out of finite range")
    return narrowed


def _u_of(v: Value, limit: UInt64, what: String) raises -> UInt64:
    var x = v.as_u64()
    if not x or x.value() > limit:
        raise Error("expected " + what + " integer")
    return x.value()


def _str_of(v: Value) raises -> String:
    var s = v.as_str()
    if not s:
        raise Error("expected string")
    return s.value()


def _f4_of(v: Value) raises -> SIMD[DType.float32, 4]:
    if not v.is_array() or v.len() != 4:
        raise Error("expected array of length 4")
    return SIMD[DType.float32, 4](
        _f32_of(v.index(0).value()),
        _f32_of(v.index(1).value()),
        _f32_of(v.index(2).value()),
        _f32_of(v.index(3).value()),
    )


def _f3_of(v: Value) raises -> SIMD[DType.float32, 4]:
    if not v.is_array() or v.len() != 3:
        raise Error("expected array of length 3")
    return SIMD[DType.float32, 4](
        _f32_of(v.index(0).value()),
        _f32_of(v.index(1).value()),
        _f32_of(v.index(2).value()),
        Float32(0.0),
    )


def _bytes_of(v: Value) raises -> List[UInt8]:
    if not v.is_array():
        raise Error("expected array")
    var out = List[UInt8]()
    for i in range(v.len()):
        out.append(UInt8(_u_of(v.index(i).value(), 255, "u8")))
    return out^


def _pos(v: Value, i: Int, name: String) raises -> Value:
    var item = v.index(i)
    if not item:
        raise Error("missing field `" + name + "`")
    return item.value().copy()


def _named(v: Value, key: String) raises -> Value:
    var item = v.get(key)
    if not item:
        raise Error("missing field `" + key + "`")
    return item.value().copy()


def _opt_f4(v: Optional[Value]) raises -> Optional[SIMD[DType.float32, 4]]:
    if not v:
        return None
    if v.value().is_null():
        return None
    return _f4_of(v.value())


def _opt_f3(v: Optional[Value]) raises -> Optional[SIMD[DType.float32, 4]]:
    if not v:
        return None
    if v.value().is_null():
        return None
    return _f3_of(v.value())


def _decode_primitive(v: Value) raises -> Primitive:
    if v.is_array():
        var n = v.len()
        if n < 10:
            raise Error("missing field in struct Primitive")
        if n > 13:
            raise Error("trailing elements in struct Primitive")
        var fade_origin = _opt_f4(v.index(10)) if n > 10 else None
        var turn = _opt_f3(v.index(11)) if n > 11 else None
        var clip_radii = _opt_f4(v.index(12)) if n > 12 else None
        return Primitive(
            UInt32(_u_of(_pos(v, 0, "node"), 0xFFFFFFFF, "u32")),
            _str_of(_pos(v, 1, "source")),
            _f4_of(_pos(v, 2, "rect")),
            _f4_of(_pos(v, 3, "radii")),
            _f4_of(_pos(v, 4, "fill")),
            _f4_of(_pos(v, 5, "border")),
            _f4_of(_pos(v, 6, "params")),
            _f4_of(_pos(v, 7, "uv")),
            _f4_of(_pos(v, 8, "clip")),
            _f4_of(_pos(v, 9, "fade")),
            fade_origin,
            turn,
            clip_radii,
        )
    if not v.is_object():
        raise Error("expected struct Primitive")
    var fade_origin = _opt_f4(v.get("fade_origin"))
    var turn = _opt_f3(v.get("turn"))
    var clip_radii = _opt_f4(v.get("clip_radii"))
    return Primitive(
        UInt32(_u_of(_named(v, "node"), 0xFFFFFFFF, "u32")),
        _str_of(_named(v, "source")),
        _f4_of(_named(v, "rect")),
        _f4_of(_named(v, "radii")),
        _f4_of(_named(v, "fill")),
        _f4_of(_named(v, "border")),
        _f4_of(_named(v, "params")),
        _f4_of(_named(v, "uv")),
        _f4_of(_named(v, "clip")),
        _f4_of(_named(v, "fade")),
        fade_origin,
        turn,
        clip_radii,
    )


def _decode_atlas(v: Value) raises -> Atlas:
    if v.is_array():
        if v.len() != 3:
            raise Error("expected struct Atlas as array of length 3")
        return Atlas(
            UInt32(_u_of(_pos(v, 0, "width"), 0xFFFFFFFF, "u32")),
            UInt32(_u_of(_pos(v, 1, "height"), 0xFFFFFFFF, "u32")),
            _bytes_of(_pos(v, 2, "data")),
        )
    if not v.is_object():
        raise Error("expected struct Atlas")
    return Atlas(
        UInt32(_u_of(_named(v, "width"), 0xFFFFFFFF, "u32")),
        UInt32(_u_of(_named(v, "height"), 0xFFFFFFFF, "u32")),
        _bytes_of(_named(v, "data")),
    )


def _decode_scene(v: Value) raises -> Scene:
    if v.is_array():
        if v.len() != 5:
            raise Error("expected struct Scene as array of length 5")
        return Scene(
            UInt32(_u_of(_pos(v, 0, "width"), 0xFFFFFFFF, "u32")),
            UInt32(_u_of(_pos(v, 1, "height"), 0xFFFFFFFF, "u32")),
            _f4_of(_pos(v, 2, "clear")),
            _decode_primitives(_pos(v, 3, "primitives")),
            _decode_atlas(_pos(v, 4, "atlas")),
        )
    if not v.is_object():
        raise Error("expected struct Scene")
    return Scene(
        UInt32(_u_of(_named(v, "width"), 0xFFFFFFFF, "u32")),
        UInt32(_u_of(_named(v, "height"), 0xFFFFFFFF, "u32")),
        _f4_of(_named(v, "clear")),
        _decode_primitives(_named(v, "primitives")),
        _decode_atlas(_named(v, "atlas")),
    )


def _decode_primitives(v: Value) raises -> List[Primitive]:
    if not v.is_array():
        raise Error("expected array")
    var out = List[Primitive]()
    for i in range(v.len()):
        out.append(_decode_primitive(v.index(i).value()))
    return out^


def atlas_from_str(text: String) raises -> Atlas:
    """Decodes an `Atlas` from object or positional JSON, rejecting duplicate keys."""
    return _decode_atlas(_parse(text))


def primitive_from_str(text: String) raises -> Primitive:
    """Decodes a `Primitive` from object or positional JSON, rejecting duplicate keys."""
    return _decode_primitive(_parse(text))


def scene_from_str(text: String) raises -> Scene:
    """Decodes a `Scene` from object or positional JSON, rejecting duplicate keys."""
    return _decode_scene(_parse(text))


def scene_from_slice(bytes: List[UInt8]) raises -> Scene:
    """Decodes a `Scene` from UTF-8 bytes (`from_slice` in the Rust module)."""
    var text = String(unsafe_from_utf8=bytes)
    return scene_from_str(text)
