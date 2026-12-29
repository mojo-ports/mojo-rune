# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/values.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Presentation, style, paint, path, transform, and numeric value validators for `sanitize_svg`.

Replacement notes:
- Upstream `SanitizeResult<T>` becomes `(value, SvgFail)`; the error side is
  None on success. Functions with no value return `SvgFail`.
- Upstream `AttrBuf::try_set_with` / `set_with` take closures. Mojo 1.3 has none, so each value
  is built in a local `String` (or `List[Float32]`) and then stored with `AttrBuf.set`.
- Upstream `PRESENTATION_ATTRS` membership is not looked up. The `match` on the attribute name
  covers the same 19 names, and any other name is `Unknown`, which is the same outcome.
- `IDENTITY_CTM` and `push_fmt_num` come from `shared_types_57_13` (the import cycle part).
- Mojo has no direct String -> Float32 constructor; numbers parse through Float64 (double rounding
  only on the slow path, which the fast path already avoids for short literals).
- Upstream `SvgLimits` is referenced by value (`SvgLimits` in svg_limits.mojo); `mod.mojo`
  is not imported here, so the sanitizer driver can import this file without a cycle.
"""

from std.collections import List
from std.ffi import external_call
from std.math import hypot, sin, cos, round
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_sanitize.path import debug_str, display_f32, parse_fast_f32
from rune_core.svg_sanitize.scratch import AttrBuf
from rune_core.svg_sanitize.shared_types_57_13 import identity_ctm, push_fmt_num


comptime MAX_STYLE_DECLARATIONS: Int = 32
# Upper bound on combined linear scale (column and row norms) across chained and nested transforms.
comptime MAX_COMBINED_SCALE: Float64 = 256.0
comptime PI_F64: Float64 = 3.141592653589793


enum PresOutcome(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `PresOutcome`: an unknown name, a dropped declaration, or an emitted attribute."""

    case Unknown
    case Drop
    case Emitted


def _slice(s: String, start: Int, end: Int) -> String:
    """Byte slice `s[start:end]` (ASCII delimiters only, so the cut points are char boundaries)."""
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def _is_ws(c: UInt8) -> Bool:
    return c == 32 or c == 9 or c == 10 or c == 12 or c == 13


def _strip_px(t: String) -> String:
    """Rust `trim_end_matches("px")`: removes every trailing `px`."""
    var out = t.copy()
    while out.byte_length() >= 2 and out.endswith("px"):
        out = _slice(out, 0, out.byte_length() - 2)
    return out^


def _trim_leading_commas(t: String) -> String:
    var b = t.as_bytes()
    var i = 0
    while i < len(b) and b[i] == 44:
        i += 1
    return _slice(t, i, len(b))


def _split_on(s: String, comma_too: Bool) -> List[String]:
    """Splits on ASCII whitespace (and on ',' when `comma_too`), dropping empty parts."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = -1
    for i in range(len(b)):
        var sep = _is_ws(b[i]) or (comma_too and b[i] == 44)
        if sep:
            if start >= 0:
                out.append(_slice(s, start, i))
                start = -1
        elif start < 0:
            start = i
    if start >= 0:
        out.append(_slice(s, start, len(b)))
    return out^


@fieldwise_init
struct SvgFail(Copyable, ImplicitlyCopyable, Movable):
    """A copyable stand-in for Rust `Box<SvgDiagnostic>` inside this file. `failed` is False for
    success. Mojo 1.3 cannot copy `SvgFail` out of a tuple, so every fallible
    helper returns this record and `to_diagnostic` converts it at the boundary."""

    var failed: Bool
    var kind: SvgDiagnosticKind
    var element: String
    var attribute: String
    var message: String

    @staticmethod
    def none() -> SvgFail:
        return SvgFail(False, SvgDiagnosticKind.InvalidValue, "", "", "")

    def __bool__(self) -> Bool:
        return self.failed

    def to_diagnostic(self) -> SvgDiagnostic:
        return SvgDiagnostic.on_attribute(self.kind, self.element, self.attribute, self.message)


def bad_attr(tag: String, attr: String, msg: String) -> SvgFail:
    return SvgFail(True, SvgDiagnosticKind.InvalidValue, tag, attr, msg)


def limit_attr(tag: String, attr: String, msg: String) -> SvgFail:
    return SvgFail(True, SvgDiagnosticKind.LimitExceeded, tag, attr, msg)


def _enum_attr(
    tag: String, attr: String, val: String, allowed: List[String]
) -> Tuple[String, SvgFail]:
    var t = String(val.strip())
    for a in allowed:
        if t == a:
            return (t, SvgFail.none())
    return ("", bad_attr(tag, attr, "invalid " + attr + " " + debug_str(val) + " on <" + tag + ">"))


def _words(*items: String) -> List[String]:
    var out = List[String]()
    for it in items:
        out.append(it)
    return out^


def _mul_affine(p: List[Float64], c: List[Float64]) -> List[Float64]:
    return [
        p[0] * c[0] + p[2] * c[1],
        p[1] * c[0] + p[3] * c[1],
        p[0] * c[2] + p[2] * c[3],
        p[1] * c[2] + p[3] * c[3],
        p[0] * c[4] + p[2] * c[5] + p[4],
        p[1] * c[4] + p[3] * c[5] + p[5],
    ]


def _check_ctm(tag: String, m: List[Float64], limits: SvgLimits) -> SvgFail:
    var max_tx = Float64(limits.max_coord) * 4.0
    var finite = True
    for v in m:
        if not (v == v and abs(v) <= 1.7976931348623157e308):
            finite = False
    var scale_ok = (
        hypot(m[0], m[1]) <= MAX_COMBINED_SCALE
        and hypot(m[2], m[3]) <= MAX_COMBINED_SCALE
        and hypot(m[0], m[2]) <= MAX_COMBINED_SCALE
        and hypot(m[1], m[3]) <= MAX_COMBINED_SCALE
    )
    if not finite or not scale_ok or abs(m[4]) > max_tx or abs(m[5]) > max_tx:
        return limit_attr(
            tag,
            "transform",
            "combined transform exceeds safe scale/translation bounds on <" + tag + ">",
        )
    return SvgFail.none()


def _to_radians(deg: Float64) -> Float64:
    # Rust `f64::to_radians`: `self * (PI / 180)`.
    return deg * (PI_F64 / 180.0)


def _libm_tan(x: Float64) -> Float64:
    # Rust `f64::tan` calls the platform libm; `std.math.tan` can differ by one ulp from it.
    return external_call["tan", Float64, Float64](x)


def _op_affine(op: String, nums: List[Float32]) -> List[Float64]:
    var n = len(nums)
    if op == "matrix":
        return [
            Float64(nums[0]), Float64(nums[1]), Float64(nums[2]),
            Float64(nums[3]), Float64(nums[4]), Float64(nums[5]),
        ]
    if op == "translate":
        var ty = Float64(nums[1]) if n > 1 else 0.0
        return [1.0, 0.0, 0.0, 1.0, Float64(nums[0]), ty]
    if op == "scale":
        var sy = Float64(nums[1]) if n > 1 else Float64(nums[0])
        return [Float64(nums[0]), 0.0, 0.0, sy, 0.0, 0.0]
    if op == "rotate":
        var rad = _to_radians(Float64(nums[0]))
        var sn = sin(rad)
        var cs = cos(rad)
        var cx = 0.0
        var cy = 0.0
        if n == 3:
            cx = Float64(nums[1])
            cy = Float64(nums[2])
        return [
            cs,
            sn,
            -sn,
            cs,
            cx - cs * cx + sn * cy,
            cy - sn * cx - cs * cy,
        ]
    if op == "skewX":
        return [1.0, 0.0, _libm_tan(_to_radians(Float64(nums[0]))), 1.0, 0.0, 0.0]
    if op == "skewY":
        return [1.0, _libm_tan(_to_radians(Float64(nums[0]))), 0.0, 1.0, 0.0, 0.0]
    return identity_ctm()


def validate_presentation_into(
    tag: String,
    name: String,
    val: String,
    mut out: AttrBuf,
    mut nums: List[Float32],
    limits: SvgLimits,
) -> Tuple[PresOutcome, SvgFail]:
    """Rust `validate_presentation_into`: the outcome, or an error."""
    if name == "fill" or name == "stroke" or name == "color":
        var buf = String()
        var err = _validate_paint_into(tag, name, val, buf, nums)
        if err:
            return (PresOutcome.Emitted, err)
        out.set(name, buf)
    elif name == "stroke-width":
        var r = parse_length(tag, name, val, 0.0, limits.max_stroke_width)
        if r[1]:
            return (PresOutcome.Emitted, r[1])
        var buf = String()
        push_fmt_num(buf, r[0])
        out.set(name, buf)
    elif name == "stroke-miterlimit":
        var r = parse_length(tag, name, val, 1.0, 100.0)
        if r[1]:
            return (PresOutcome.Emitted, r[1])
        var buf = String()
        push_fmt_num(buf, r[0])
        out.set(name, buf)
    elif name == "stroke-linecap":
        var e = _enum_attr(tag, name, val, _words("butt", "round", "square"))
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "stroke-linejoin":
        var e = _enum_attr(tag, name, val, _words("miter", "round", "bevel"))
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "stroke-dasharray":
        var buf = String()
        var err = _validate_dasharray_into(tag, val, limits, buf)
        if err:
            return (PresOutcome.Emitted, err)
        out.set(name, buf)
    elif name == "stroke-dashoffset":
        var r = parse_length(tag, name, val, -1024.0, 1024.0)
        if r[1]:
            return (PresOutcome.Emitted, r[1])
        var buf = String()
        push_fmt_num(buf, r[0])
        out.set(name, buf)
    elif name == "fill-rule" or name == "clip-rule":
        var e = _enum_attr(tag, name, val, _words("nonzero", "evenodd"))
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "opacity" or name == "fill-opacity" or name == "stroke-opacity":
        var r = _parse_opacity(tag, name, val)
        if r[1]:
            return (PresOutcome.Emitted, r[1])
        var buf = String()
        push_fmt_num(buf, r[0])
        out.set(name, buf)
    elif name == "paint-order":
        var buf = String()
        var err = _validate_paint_order_into(tag, val, buf)
        if err:
            return (PresOutcome.Emitted, err)
        out.set(name, buf)
    elif name == "shape-rendering":
        var e = _enum_attr(
            tag,
            name,
            val,
            _words("auto", "optimizeSpeed", "crispEdges", "geometricPrecision"),
        )
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "vector-effect":
        var e = _enum_attr(tag, name, val, _words("none", "non-scaling-stroke"))
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "visibility":
        var e = _enum_attr(tag, name, val, _words("visible", "hidden", "collapse"))
        if e[1]:
            return (PresOutcome.Emitted, e[1])
        out.set(name, e[0])
    elif name == "display":
        var t = String(val.strip())
        if t == "none":
            out.set(name, "none")
        elif t == "inline" or t == "block" or t == "initial":
            return (PresOutcome.Drop, SvgFail.none())
        else:
            return (
                PresOutcome.Emitted,
                bad_attr(tag, name, "invalid display " + debug_str(val) + " on <" + tag + ">"),
            )
    else:
        return (PresOutcome.Unknown, SvgFail.none())
    return (PresOutcome.Emitted, SvgFail.none())


def validate_safe_style(
    tag: String,
    style: String,
    mut out: AttrBuf,
    mut nums: List[Float32],
    limits: SvgLimits,
) -> SvgFail:
    """Rust `validate_safe_style`: CSS declarations that map onto presentation attributes."""
    if "\\" in style or "/*" in style:
        return SvgFail(
            True,
            SvgDiagnosticKind.DisallowedCssProperty,
            tag,
            "style",
            "disallowed CSS escape or comment in style on <" + tag + ">",
        )
    var count = 0
    for raw_decl in style.split(";"):
        var decl = String(raw_decl.strip())
        if decl.byte_length() == 0:
            continue
        count += 1
        if count > MAX_STYLE_DECLARATIONS:
            return limit_attr(
                tag,
                "style",
                "style exceeds " + String(MAX_STYLE_DECLARATIONS) + " declarations on <" + tag + ">",
            )
        var colon = decl.find(":").or_else(-1)
        if colon < 0:
            return bad_attr(
                tag, "style", "malformed style declaration " + debug_str(decl) + " on <" + tag + ">"
            )
        var prop = String(_slice(decl, 0, colon).strip())
        var val = String(_slice(decl, colon + 1, decl.byte_length()).strip())
        if prop == "color" and _is_safe_css_var(val):
            continue
        if tag == "svg" and prop == "overflow" and (
            val == "visible" or val == "hidden" or val == "auto" or val == "scroll"
        ):
            continue
        var r = validate_presentation_into(tag, prop, val, out, nums, limits)
        if r[1]:
            return r[1]
        if r[0] == PresOutcome.Drop:
            out.remove(prop)
        elif r[0] == PresOutcome.Unknown:
            return SvgFail(
                True,
                SvgDiagnosticKind.DisallowedCssProperty,
                tag,
                prop,
                "disallowed CSS property " + debug_str(prop) + " in style on <" + tag + ">",
            )
    return SvgFail.none()


def _is_safe_css_var(val: String) -> Bool:
    if not val.startswith("var(--") or not val.endswith(")"):
        return False
    var n = val.byte_length()
    if n < 7:
        return False
    var inner = _slice(val, 6, n - 1)
    var m = inner.byte_length()
    if m == 0 or m > 64:
        return False
    var b = inner.as_bytes()
    for i in range(m):
        var c = b[i]
        var alnum = (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
        if not (alnum or c == 45 or c == 95):
            return False
    return True


def _hex_digit(v: Int) -> String:
    var digits = "0123456789abcdef"
    return _slice(digits, v, v + 1)


def _hex2(v: Int) -> String:
    return _hex_digit(v // 16) + _hex_digit(v % 16)


def _is_hexdigit(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 70) or (c >= 97 and c <= 102)


def _validate_paint_into(
    tag: String, attr: String, raw: String, mut out: String, mut nums: List[Float32]
) -> SvgFail:
    var t = String(raw.strip())
    if t == "none" or t == "currentColor" or t == "inherit":
        out += t
    elif t == "transparent":
        out += "none"
    elif t == "black":
        out += "#000000"
    elif t == "white":
        out += "#ffffff"
    elif t.startswith("#"):
        var hex = _slice(t, 1, t.byte_length())
        var hb = hex.as_bytes()
        var all_hex = True
        for c in hb:
            if not _is_hexdigit(c):
                all_hex = False
        var n = hex.byte_length()
        if (n == 3 or n == 4 or n == 6 or n == 8) and all_hex:
            out += t
        else:
            return bad_attr(tag, attr, "invalid hex color " + debug_str(t) + " in " + attr + " on <" + tag + ">")
    elif t.startswith("rgb(") and t.endswith(")"):
        return _parse_rgb_hex_into(
            tag, attr, _slice(t, 4, t.byte_length() - 1), False, out, nums
        )
    elif t.startswith("rgba(") and t.endswith(")"):
        return _parse_rgb_hex_into(
            tag, attr, _slice(t, 5, t.byte_length() - 1), True, out, nums
        )
    else:
        return bad_attr(tag, attr, "disallowed paint value " + debug_str(t) + " in " + attr + " on <" + tag + ">")
    return SvgFail.none()


def _parse_rgb_hex_into(
    tag: String,
    attr: String,
    args: String,
    with_alpha: Bool,
    mut out: String,
    mut nums: List[Float32],
) -> SvgFail:
    var err = parse_numbers_into(tag, attr, args, 4, nums)
    if err:
        return err
    var want = 4 if with_alpha else 3
    if len(nums) != want:
        return bad_attr(tag, attr, "invalid rgb/rgba color in " + attr + " on <" + tag + ">")
    var chans = List[Int]()
    for k in range(3):
        var v = nums[k]
        if not (v >= 0.0 and v <= 255.0):
            return bad_attr(
                tag,
                attr,
                "rgb channel " + display_f32(v) + " out of [0, 255] in " + attr + " on <" + tag + ">",
            )
        chans.append(Int(round(Float64(v))))
    if with_alpha:
        var a_in = nums[3]
        if not (a_in >= 0.0 and a_in <= 1.0):
            return bad_attr(tag, attr, "rgba alpha out of [0, 1] in " + attr + " on <" + tag + ">")
        var a = Int(round(Float64(a_in) * 255.0))
        out += "#" + _hex2(chans[0]) + _hex2(chans[1]) + _hex2(chans[2]) + _hex2(a)
    else:
        out += "#" + _hex2(chans[0]) + _hex2(chans[1]) + _hex2(chans[2])
    return SvgFail.none()


def _validate_dasharray_into(
    tag: String, raw: String, limits: SvgLimits, mut out: String
) -> SvgFail:
    var t = String(raw.strip())
    if t == "none":
        out += "none"
        return SvgFail.none()
    var count = 0
    var sum = Float32(0.0)
    var parts = _split_on(t, True)
    for part in parts:
        if UInt(count) >= limits.max_dash_entries:
            return limit_attr(
                tag,
                "stroke-dasharray",
                "stroke-dasharray exceeds " + String(Int(limits.max_dash_entries)) + " entries on <" + tag + ">",
            )
        var r = parse_length(tag, "stroke-dasharray", part, 0.0, 1024.0)
        if r[1]:
            return r[1]
        sum += r[0]
        if count > 0:
            out += " "
        push_fmt_num(out, r[0])
        count += 1
    if count == 0 or sum < limits.min_dash_sum:
        return bad_attr(
            tag, "stroke-dasharray", "stroke-dasharray " + debug_str(raw) + " invalid or too fine on <" + tag + ">"
        )
    return SvgFail.none()


def _validate_paint_order_into(tag: String, raw: String, mut out: String) -> SvgFail:
    var t = String(raw.strip())
    if t == "normal":
        out += "normal"
        return SvgFail.none()
    var kept = List[String]()
    for tok in _split_on(t, False):
        if not (tok == "fill" or tok == "stroke" or tok == "markers") or tok in kept:
            return bad_attr(tag, "paint-order", "invalid paint-order " + debug_str(raw) + " on <" + tag + ">")
        kept.append(tok)
    if len(kept) == 0:
        return bad_attr(tag, "paint-order", "empty paint-order on <" + tag + ">")
    for i in range(len(kept)):
        if i > 0:
            out += " "
        out += kept[i]
    return SvgFail.none()


def validate_preserve_aspect_ratio(raw: String) -> SvgFail:
    var parts = _split_on(raw, False)
    var err = bad_attr("svg", "preserveAspectRatio", "invalid preserveAspectRatio " + debug_str(raw) + " on <svg>")
    if len(parts) == 0 or len(parts) > 2:
        return err
    var first = parts[0]
    var has_second = len(parts) == 2
    if first == "none":
        if has_second:
            return err
        return SvgFail.none()
    var align_ok = (
        first == "xMinYMin" or first == "xMidYMin" or first == "xMaxYMin"
        or first == "xMinYMid" or first == "xMidYMid" or first == "xMaxYMid"
        or first == "xMinYMax" or first == "xMidYMax" or first == "xMaxYMax"
    )
    var meet_ok = (not has_second) or parts[1] == "meet" or parts[1] == "slice"
    if align_ok and meet_ok:
        return SvgFail.none()
    return err


def parse_root_dim(
    attr: String, raw: String, limits: SvgLimits
) -> Tuple[Float32, Bool, SvgFail]:
    """Rust `parse_root_dim`: `(value, has_value, error)`. A percentage gives `has_value = False`."""
    var t = String(raw.strip())
    if t.endswith("%"):
        var pct = _slice(t, 0, t.byte_length() - 1)
        var p = parse_finite("svg", attr, pct)
        if p[1]:
            return (0.0, False, p[1])
        if not (p[0] >= 0.0 and p[0] <= 1000.0) or p[0] == 0.0:
            return (
                0.0,
                False,
                limit_attr("svg", attr, attr + " percentage " + debug_str(raw) + " out of bounds on <svg>"),
            )
        return (0.0, False, SvgFail.none())
    var r = parse_length("svg", attr, t, limits.min_view_dim, limits.max_view_dim)
    return (r[0], not r[1].failed, r[1])


def validate_points_into(
    tag: String,
    raw: String,
    limits: SvgLimits,
    mut out: String,
    mut nums: List[Float32],
) -> SvgFail:
    if UInt(raw.byte_length()) > limits.max_path_bytes:
        return limit_attr(
            tag,
            "points",
            "<" + tag + "> points exceed " + String(Int(limits.max_path_bytes)) + " byte limit",
        )
    var err = parse_numbers_into(tag, "points", raw, Int(limits.max_points_numbers), nums)
    if err:
        return err
    var n = len(nums)
    if n < 4 or n % 2 != 0:
        return bad_attr(tag, "points", "invalid points list on <" + tag + ">")
    var lim = limits.max_coord
    for v in nums:
        if not (v >= -lim and v <= lim):
            return limit_attr(tag, "points", "points coordinate out of bounds on <" + tag + ">")
    _push_fmt_num_list(out, nums)
    return SvgFail.none()


def validate_transform_into(
    tag: String,
    raw: String,
    parent_ctm: List[Float64],
    limits: SvgLimits,
    mut out: String,
    mut nums: List[Float32],
) -> Tuple[List[Float64], SvgFail]:
    """Rust `validate_transform_into`: returns the composed CTM, or an error."""
    var ctm = parent_ctm.copy()
    var op_count = 0
    var rest = String(raw.strip())
    while rest.byte_length() > 0:
        if UInt(op_count) >= limits.max_transform_ops:
            return (ctm^, limit_attr(tag, "transform", "too many transform operations on <" + tag + ">"))
        var open_at = rest.find("(").or_else(-1)
        if open_at < 0:
            return (ctm^, bad_attr(tag, "transform", "malformed transform " + debug_str(raw) + " on <" + tag + ">"))
        var name = _slice(rest, 0, open_at)
        var after = _slice(rest, open_at + 1, rest.byte_length())
        var close_at = after.find(")").or_else(-1)
        if close_at < 0:
            return (ctm^, bad_attr(tag, "transform", "unclosed transform " + debug_str(raw) + " on <" + tag + ">"))
        var args = _slice(after, 0, close_at)
        var tail = _slice(after, close_at + 1, after.byte_length())
        var op = String(_trim_leading_commas(String(name.strip())).strip())
        var perr = parse_numbers_into(tag, "transform", args, 6, nums)
        if perr:
            return (ctm^, perr)
        var n = len(nums)
        var valid_arity: Bool
        if op == "matrix":
            valid_arity = (
                n == 6
                and _all_in(nums, 0, 4, limits.max_scale)
                and _all_in(nums, 4, 6, limits.max_coord)
            )
        elif op == "translate":
            valid_arity = (n == 1 or n == 2) and _all_in(nums, 0, n, limits.max_coord)
        elif op == "scale":
            valid_arity = (n == 1 or n == 2) and _all_in(nums, 0, n, limits.max_scale)
        elif op == "rotate":
            valid_arity = (
                (n == 1 or n == 3)
                and abs(nums[0]) <= 36_000.0
                and _all_in(nums, 1, n, limits.max_coord)
            )
        elif op == "skewX" or op == "skewY":
            valid_arity = n == 1 and _all_in(nums, 0, n, limits.max_skew_deg)
        else:
            return (
                ctm^,
                bad_attr(tag, "transform", "disallowed transform function " + debug_str(op) + " on <" + tag + ">"),
            )
        if not valid_arity:
            return (
                ctm^,
                bad_attr(tag, "transform", "invalid transform " + debug_str(op) + " arguments on <" + tag + ">"),
            )
        ctm = _mul_affine(ctm, _op_affine(op, nums))
        var cerr = _check_ctm(tag, ctm, limits)
        if cerr:
            return (ctm^, cerr)
        if op_count > 0:
            out += " "
        out += op
        out += "("
        _push_fmt_num_list(out, nums)
        out += ")"
        op_count += 1
        rest = String(_trim_leading_commas(String(tail.strip())).strip())
    return (ctm^, SvgFail.none())


def _all_in(nums: List[Float32], lo: Int, hi: Int, bound: Float32) -> Bool:
    for i in range(lo, hi):
        if not (nums[i] >= -bound and nums[i] <= bound):
            return False
    return True


def parse_numbers_into(
    tag: String, attr: String, s: String, max: Int, mut out: List[Float32]
) -> SvgFail:
    """Rust `parse_numbers_into`: splits on commas, whitespace and sign boundaries."""
    out.clear()
    var b = s.as_bytes()
    var start = -1
    var prev: UInt8 = 32
    for i in range(len(b)):
        var c = b[i]
        var sign_split = (c == 45 or c == 43) and not (prev == 101 or prev == 69)
        var sep = c == 44 or _is_ws(c)
        if (sep or (sign_split and start >= 0)) and start >= 0:
            var err = _push_num(tag, attr, _slice(s, start, i), max, out)
            if err:
                return err
            start = -1
        if not sep and start < 0:
            start = i
        prev = c
    if start >= 0:
        var err = _push_num(tag, attr, _slice(s, start, len(b)), max, out)
        if err:
            return err
    return SvgFail.none()


def _push_num(
    tag: String, attr: String, slice: String, max: Int, mut out: List[Float32]
) -> SvgFail:
    if len(out) >= max:
        return limit_attr(tag, attr, "too many numeric arguments in " + attr + " on <" + tag + ">")
    var r = parse_finite(tag, attr, slice)
    if r[1]:
        return r[1]
    out.append(r[0])
    return SvgFail.none()


def parse_finite(tag: String, attr: String, s: String) -> Tuple[Float32, SvgFail]:
    var t = String(s.strip())
    var fast = parse_fast_f32(t)
    if fast:
        return (fast.value(), SvgFail.none())
    try:
        var v = Float32(Float64(t))
        if not (v == v and abs(v) <= 3.4028234663852886e38):
            return (
                Float32(0.0),
                bad_attr(tag, attr, "non-finite number " + debug_str(s) + " in " + attr + " on <" + tag + ">"),
            )
        return (v, SvgFail.none())
    except:
        return (
            Float32(0.0),
            bad_attr(tag, attr, "invalid number " + debug_str(s) + " in " + attr + " on <" + tag + ">"),
        )


def parse_coord(
    tag: String, attr: String, s: String, limits: SvgLimits
) -> Tuple[Float32, SvgFail]:
    var r = parse_finite(tag, attr, _strip_px(String(s.strip())))
    if r[1]:
        return r
    if not (r[0] >= -limits.max_coord and r[0] <= limits.max_coord):
        return (
            Float32(0.0),
            limit_attr(tag, attr, attr + " coordinate " + debug_str(s) + " out of bounds on <" + tag + ">"),
        )
    return r


def parse_nonneg(
    tag: String, attr: String, s: String, limits: SvgLimits
) -> Tuple[Float32, SvgFail]:
    var r = parse_coord(tag, attr, s, limits)
    if r[1]:
        return r
    if r[0] < 0.0:
        return (Float32(0.0), bad_attr(tag, attr, "negative " + attr + " " + debug_str(s) + " on <" + tag + ">"))
    return r


def parse_length(
    tag: String, attr: String, s: String, min: Float32, max: Float32
) -> Tuple[Float32, SvgFail]:
    var r = parse_finite(tag, attr, _strip_px(String(s.strip())))
    if r[1]:
        return r
    if not (r[0] >= min and r[0] <= max):
        return (
            Float32(0.0),
            limit_attr(
                tag,
                attr,
                "dimension "
                + debug_str(s)
                + " out of ["
                + display_f32(min)
                + ", "
                + display_f32(max)
                + "] in "
                + attr
                + " on <"
                + tag
                + ">",
            ),
        )
    return r


def _parse_opacity(tag: String, attr: String, s: String) -> Tuple[Float32, SvgFail]:
    var t = String(s.strip())
    var r: Tuple[Float32, SvgFail]
    if t.endswith("%"):
        r = parse_finite(tag, attr, _slice(t, 0, t.byte_length() - 1))
        if r[1]:
            return r
        r = (r[0] / 100.0, SvgFail.none())
    else:
        r = parse_finite(tag, attr, t)
        if r[1]:
            return r
    var v = r[0]
    if v < 0.0:
        v = 0.0
    if v > 1.0:
        v = 1.0
    return (v, SvgFail.none())


def parse_clock(tag: String, attr: String, s: String) -> Tuple[Float32, SvgFail]:
    var t = String(s.strip())
    if t.endswith("ms"):
        var r = parse_finite(tag, attr, _slice(t, 0, t.byte_length() - 2))
        return (r[0] / 1000.0, r[1])
    if t.endswith("min"):
        var r = parse_finite(tag, attr, _slice(t, 0, t.byte_length() - 3))
        return (r[0] * 60.0, r[1])
    if t.endswith("h"):
        var r = parse_finite(tag, attr, _slice(t, 0, t.byte_length() - 1))
        return (r[0] * 3600.0, r[1])
    if t.endswith("s"):
        return parse_finite(tag, attr, _slice(t, 0, t.byte_length() - 1))
    return parse_finite(tag, attr, t)


def _push_fmt_num_list(mut out: String, nums: List[Float32]):
    for i in range(len(nums)):
        if i > 0:
            out += " "
        push_fmt_num(out, nums[i])


def validate_dasharray_into(
    tag: String, raw: String, limits: SvgLimits, mut out: String
) -> SvgFail:
    """Public entry for anim.mojo (Rust `pub(super) validate_dasharray_into`)."""
    return _validate_dasharray_into(tag, raw, limits, out)


def push_fmt_num_list(mut out: String, nums: List[Float32]):
    """Public entry for anim.mojo (Rust `pub(super) push_fmt_num_list`)."""
    _push_fmt_num_list(out, nums)
