# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/validate/anim.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`<animate>`, `<animateTransform>` and `<set>` attribute validators for `sanitize_svg`.

Replacement notes:
- Upstream `SanitizeResult<()>` becomes `SvgFail` (`if err: return err`).
- `RawAttrBuf` owns its name and value strings, so the upstream `src: &str` parameter is dropped.
- Upstream `push_with` / `try_push_with` closures are replaced by building the value in a local
  `String` and storing it with `AttrBuf.push`.
- Upstream `validate_keyframe_list_into` takes a closure. Here the per-item work is selected by a
  `_KF_*` mode constant in `_keyframe_item`, and the error order (count limit, then item error) is kept.
- `check_forbidden_attr`, the value helpers and `push_fmt_num` are imported, not redefined.
"""

from std.collections import List

from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.path import debug_str
from rune_core.svg_sanitize.scratch import AnimKind, AttrBuf, RawAttrBuf, WorkScratch, anim_tag
from rune_core.svg_sanitize.shared_types_57_13 import push_fmt_num
from rune_core.svg_sanitize.validate.mod import check_forbidden_attr
from rune_core.svg_sanitize.values import (
    SvgFail,
    bad_attr,
    limit_attr,
    parse_clock,
    parse_finite,
    parse_numbers_into,
    push_fmt_num_list,
    validate_dasharray_into,
)

# Keyframe item modes for `_keyframes_into` (Rust closures passed to `validate_keyframe_list_into`).
comptime _KF_DASH: Int = 0
comptime _KF_VALUES: Int = 1
comptime _KF_TIMES: Int = 2
comptime _KF_SPLINES: Int = 3


def _exact_enum(
    tag: String, attr: String, val: String, ok: List[String]
) -> Tuple[String, SvgFail]:
    """Rust `exact_enum`: `val` must equal one of `ok` with no trimming."""
    for a in ok:
        if val == a:
            return (val.copy(), SvgFail.none())
    return ("", bad_attr(tag, attr, "invalid " + attr + " " + debug_str(val) + " on <" + tag + ">"))


def _push_clock_attr(
    tag: String, attr: String, val: String, min_v: Float32, max_v: Float32, mut out: String
) -> SvgFail:
    """Rust `push_clock_attr`: writes the clock as seconds with an `s` suffix."""
    var r = parse_clock(tag, attr, val)
    if r[1]:
        return r[1]
    var secs = r[0]
    if not (secs >= min_v and secs <= max_v):
        return limit_attr(tag, attr, attr + " " + debug_str(val) + " out of bounds on <" + tag + ">")
    push_fmt_num(out, secs)
    out += "s"
    return SvgFail.none()


def _split_semicolon(s: String) -> List[String]:
    """Rust `str::split(';')`: keeps empty parts."""
    var out = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b)):
        if b[i] == 59:
            out.append(String(unsafe_from_utf8=b[start:i]))
            start = i + 1
    out.append(String(unsafe_from_utf8=b[start:]))
    return out^


def _keyframe_item(
    mode: Int,
    tag: String,
    attr: String,
    p: String,
    limits: SvgLimits,
    mut nums: List[Float32],
    mut clean: String,
) -> SvgFail:
    """One trimmed, non-empty keyframe item. Appends its canonical form to `clean`."""
    if mode == _KF_DASH:
        return validate_dasharray_into(tag, p, limits, clean)
    if mode == _KF_VALUES:
        var nerr = parse_numbers_into(tag, "values", p, 3, nums)
        if nerr:
            return nerr
        var bad = len(nums) == 0
        for i in range(len(nums)):
            if abs(nums[i]) > 36_000.0:
                bad = True
        if bad:
            return bad_attr(tag, "values", "invalid keyframe value " + debug_str(p) + " on <" + tag + ">")
        push_fmt_num_list(clean, nums)
        return SvgFail.none()
    if mode == _KF_TIMES:
        var r = parse_finite(tag, "keyTimes", p)
        if r[1]:
            return r[1]
        if not (r[0] >= 0.0 and r[0] <= 1.0):
            return bad_attr(
                tag, "keyTimes", "keyTimes value " + debug_str(p) + " out of [0, 1] on <" + tag + ">"
            )
        push_fmt_num(clean, r[0])
        return SvgFail.none()
    # _KF_SPLINES
    var serr = parse_numbers_into(tag, "keySplines", p, 4, nums)
    if serr:
        return serr
    if (
        len(nums) != 4
        or not (nums[0] >= 0.0 and nums[0] <= 1.0)
        or not (nums[2] >= 0.0 and nums[2] <= 1.0)
        or not (nums[1] >= limits.min_spline_y and nums[1] <= limits.max_spline_y)
        or not (nums[3] >= limits.min_spline_y and nums[3] <= limits.max_spline_y)
    ):
        return bad_attr(
            tag, "keySplines", "invalid keySplines segment " + debug_str(p) + " on <" + tag + ">"
        )
    push_fmt_num_list(clean, nums)
    return SvgFail.none()


def _keyframes_into(
    tag: String,
    attr: String,
    val: String,
    limits: SvgLimits,
    mode: Int,
    mut nums: List[Float32],
    mut clean: String,
) -> SvgFail:
    """Rust `validate_keyframe_list_into`: `;`-separated items, empty items skipped."""
    var parts = _split_semicolon(val)
    var max_kf = Int(limits.max_keyframes)
    var count = 0
    for raw_count in range(len(parts)):
        if raw_count > max_kf:
            return limit_attr(tag, attr, attr + " count out of bounds on <" + tag + ">")
        var p = String(parts[raw_count].strip())
        if p.byte_length() == 0:
            continue
        if count >= max_kf:
            return limit_attr(tag, attr, attr + " count out of bounds on <" + tag + ">")
        if count > 0:
            clean += ";"
        var ierr = _keyframe_item(mode, tag, attr, p, limits, nums, clean)
        if ierr:
            return ierr
        count += 1
    if count == 0:
        if mode == _KF_DASH or mode == _KF_VALUES:
            return bad_attr(tag, attr, "empty values on <" + tag + ">")
        return bad_attr(tag, attr, attr + " count out of bounds on <" + tag + ">")
    return SvgFail.none()


def _attr_name_ok(kind: AnimKind, val: String) -> Bool:
    """Rust `attributeName` allow-list, per element kind."""
    if kind == AnimKind.AnimateTransform:
        return val == "transform"
    var names: List[String] = [
        "r", "cx", "cy", "rx", "ry", "x", "y", "width", "height",
        "x1", "y1", "x2", "y2", "opacity", "fill-opacity", "stroke-opacity",
        "stroke-width", "stroke-dashoffset", "stroke-dasharray",
    ]
    for n in names:
        if val == n:
            return True
    return False


def validate_anim(
    kind: AnimKind,
    raw_attrs: RawAttrBuf,
    mut out: AttrBuf,
    mut work: WorkScratch,
    limits: SvgLimits,
) -> SvgFail:
    """Rust `validate_anim`: validates one `<animate>`, `<animateTransform>` or `<set>` tag and
    writes its canonical attributes into `out`."""
    out.clear()
    var tag = anim_tag(kind)
    # Rust: the first `attributeName`, if any, decides whether values are stroke-dasharray lists.
    var is_dasharray = False
    if kind != AnimKind.AnimateTransform:
        for i in range(raw_attrs.count()):
            if raw_attrs.names[i] == "attributeName":
                is_dasharray = raw_attrs.values[i] == "stroke-dasharray"
                break
    var has_attr = False
    var has_dur = False
    var has_values_or_to = False

    for i in range(raw_attrs.count()):
        var name = raw_attrs.names[i].copy()
        var val = raw_attrs.values[i].copy()
        var ferr = check_forbidden_attr(tag, name, val, work)
        if ferr:
            return ferr

        if name == "attributeName":
            if not _attr_name_ok(kind, val):
                return SvgFail(
                    True,
                    SvgDiagnosticKind.DisallowedAttribute,
                    tag,
                    "attributeName",
                    "disallowed attributeName " + debug_str(val) + " on <" + tag + ">",
                )
            has_attr = True
            out.push("attributeName", val)
        elif name == "type" and kind == AnimKind.AnimateTransform:
            var tys: List[String] = ["translate", "scale", "rotate", "skewX", "skewY"]
            var ok = False
            for t in tys:
                if val == t:
                    ok = True
            if not ok:
                return bad_attr(tag, "type", "disallowed type " + debug_str(val) + " on <" + tag + ">")
            out.push("type", val)
        elif name == "dur":
            if kind == AnimKind.Set and String(val.strip()) == "indefinite":
                out.push("dur", "indefinite")
            else:
                var dbuf = String()
                var derr = _push_clock_attr(
                    tag, "dur", val, limits.min_dur_secs, limits.max_clock_secs, dbuf
                )
                if derr:
                    return derr
                out.push("dur", dbuf)
            has_dur = True
        elif name == "begin":
            var bbuf = String()
            var berr = _push_clock_attr(
                tag, "begin", val, -limits.max_clock_secs, limits.max_clock_secs, bbuf
            )
            if berr:
                return berr
            out.push("begin", bbuf)
        elif name == "repeatCount":
            var t = String(val.strip())
            if t == "indefinite":
                out.push("repeatCount", "indefinite")
            else:
                var pr = parse_finite(tag, "repeatCount", t)
                if pr[1]:
                    return pr[1]
                var n = pr[0]
                if not (n >= 0.001 and n <= limits.max_repeat_count):
                    return limit_attr(
                        tag, "repeatCount", "invalid repeatCount " + debug_str(val) + " on <" + tag + ">"
                    )
                var rbuf = String()
                push_fmt_num(rbuf, n)
                out.push("repeatCount", rbuf)
        elif name == "calcMode":
            var ok_cm: List[String] = ["linear", "discrete", "spline", "paced"]
            var e_cm = _exact_enum(tag, "calcMode", val, ok_cm)
            if e_cm[1]:
                return e_cm[1]
            out.push("calcMode", e_cm[0])
        elif name == "fill":
            var ok_fill: List[String] = ["freeze", "remove"]
            var e_fill = _exact_enum(tag, "fill", val, ok_fill)
            if e_fill[1]:
                return e_fill[1]
            out.push("fill", e_fill[0])
        elif name == "additive":
            var ok_add: List[String] = ["replace", "sum"]
            var e_add = _exact_enum(tag, "additive", val, ok_add)
            if e_add[1]:
                return e_add[1]
            out.push("additive", e_add[0])
        elif name == "values":
            var vbuf = String()
            var mode = _KF_DASH if is_dasharray else _KF_VALUES
            var verr = _keyframes_into(tag, "values", val, limits, mode, work.nums, vbuf)
            if verr:
                return verr
            out.push("values", vbuf)
            has_values_or_to = True
        elif name == "from" or name == "to" or name == "by":
            if is_dasharray:
                if name == "by":
                    return bad_attr(
                        tag, "by", "'by' is not supported for stroke-dasharray on <" + tag + ">"
                    )
                var dbuf2 = String()
                var dberr = validate_dasharray_into(tag, val, limits, dbuf2)
                if dberr:
                    return dberr
                out.push(name, dbuf2)
            else:
                var nerr = parse_numbers_into(tag, name, val, 3, work.nums)
                if nerr:
                    return nerr
                var bad = len(work.nums) == 0
                for j in range(len(work.nums)):
                    if abs(work.nums[j]) > 36_000.0:
                        bad = True
                if bad:
                    return bad_attr(tag, name, "invalid " + name + " " + debug_str(val) + " on <" + tag + ">")
                var nbuf = String()
                push_fmt_num_list(nbuf, work.nums)
                out.push(name, nbuf)
            if name != "from":
                has_values_or_to = True
        elif name == "keyTimes":
            var kbuf = String()
            var kerr = _keyframes_into(tag, "keyTimes", val, limits, _KF_TIMES, work.nums, kbuf)
            if kerr:
                return kerr
            out.push("keyTimes", kbuf)
        elif name == "keySplines":
            var sbuf = String()
            var serr = _keyframes_into(tag, "keySplines", val, limits, _KF_SPLINES, work.nums, sbuf)
            if serr:
                return serr
            out.push("keySplines", sbuf)
        elif name == "id" or name == "attributeType":
            pass
        else:
            return SvgFail(
                True,
                SvgDiagnosticKind.DisallowedAttribute,
                tag,
                name,
                "disallowed attribute " + debug_str(name) + " on <" + tag + ">",
            )

    if not has_attr or not has_values_or_to or (kind != AnimKind.Set and not has_dur):
        return SvgFail(
            True,
            SvgDiagnosticKind.InvalidValue,
            tag,
            "",
            "incomplete <" + tag + "> element",
        )
    return SvgFail.none()
