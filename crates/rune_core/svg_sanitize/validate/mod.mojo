# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/validate.rs (without `mod anim` and its re-export, which are ported in validate/anim.mojo)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Attribute and value validators for `sanitize_svg`: forbidden names and references, root, metadata,
group, and shape attributes.

Replacement notes:
- Upstream `SanitizeResult<T>` becomes `SvgFail` (`if err: return err`). Validators that return a
  value write it to a `mut` out-parameter (`view_side`, `tx`, `ty` for the root; `ctm` for group and shape).
- `RawAttrBuf` owns its name and value strings, so the upstream `src: &str` parameter is not needed
  and is dropped. `validate_metadata`, `validate_group` and `validate_shape` take no source string.
- Upstream `const FORBIDDEN_ATTRS` / `FORBIDDEN_REFS` are `forbidden_attrs()` / `forbidden_refs()`
  (Mojo 1.3 has no comptime `List`), the same convention as `presentation_attrs()` in `mod.mojo`.
- Upstream closures passed to `AttrBuf::push_with` / `set_with` are replaced by building the value
  in a local `String` and storing it with `AttrBuf.push` or `AttrBuf.set`.
- Upstream `validate_presentation_into`, `validate_safe_style` and the other value helpers come from
  `values.mojo` and are imported, not redefined. `mod anim` is not part of this file.
"""

from std.collections import List

from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_sanitize.path import debug_str, validate_path_data
from rune_core.svg_sanitize.scratch import AttrBuf, RawAttrBuf, ShapeKind, WorkScratch, shape_tag
from rune_core.svg_sanitize.shared_types_57_13 import push_fmt_num
from rune_core.svg_sanitize.values import (
    PresOutcome,
    SvgFail,
    bad_attr,
    limit_attr,
    parse_coord,
    parse_finite,
    parse_length,
    parse_nonneg,
    parse_numbers_into,
    parse_root_dim,
    validate_points_into,
    validate_presentation_into,
    validate_preserve_aspect_ratio,
    validate_safe_style,
    validate_transform_into,
)


def forbidden_attrs() -> List[String]:
    """Rust `FORBIDDEN_ATTRS` (17 entries)."""
    var out = List[String]()
    out.append("href")
    out.append("src")
    out.append("action")
    out.append("formaction")
    out.append("data")
    out.append("poster")
    out.append("background")
    out.append("dynsrc")
    out.append("lowsrc")
    out.append("filter")
    out.append("clip-path")
    out.append("clippath")
    out.append("mask")
    out.append("marker")
    out.append("marker-start")
    out.append("marker-mid")
    out.append("marker-end")
    return out^


def forbidden_refs() -> List[String]:
    """Rust `FORBIDDEN_REFS` (15 entries). Each contains `(`, `:` or `@`, so `check_forbidden_attr`
    can prefilter on those bytes."""
    var out = List[String]()
    out.append("url(")
    out.append("javascript:")
    out.append("vbscript:")
    out.append("data:")
    out.append("http:")
    out.append("https:")
    out.append("file:")
    out.append("ftp:")
    out.append("blob:")
    out.append("filesystem:")
    out.append("about:")
    out.append("ws:")
    out.append("wss:")
    out.append("expression(")
    out.append("@import")
    return out^


def _finite32(v: Float32) -> Bool:
    return v == v and abs(v) <= 3.4028234663852886e38


def _fold_lower(s: String) -> String:
    """Rust `make_ascii_lowercase`: folds ASCII `A`-`Z` only."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=out)


def _has_upper(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            return True
    return False


def _local_name(s: String) -> String:
    """Rust `rsplit_once(':')` local part: the text after the last `:`, or the whole string."""
    var b = s.as_bytes()
    var cut = -1
    for i in range(len(b)):
        if b[i] == 58:
            cut = i
    if cut < 0:
        return s.copy()
    return String(unsafe_from_utf8=b[cut + 1 :])


def _fail_from_diag(var d: SvgDiagnostic) -> SvgFail:
    """Converts a path-scan diagnostic (`validate_path_data` returns `Optional[SvgDiagnostic]`) to `SvgFail`."""
    return SvgFail(
        True,
        d.kind,
        d.element.or_else(""),
        d.attribute.or_else(""),
        d.message.copy(),
    )


def _disallowed_attr(tag: String, name: String) -> SvgFail:
    return SvgFail(
        True,
        SvgDiagnosticKind.DisallowedAttribute,
        tag,
        name,
        "disallowed attribute " + debug_str(name) + " on <" + tag + ">",
    )


def check_forbidden_attr(
    tag: String, name: String, val: String, mut work: WorkScratch
) -> SvgFail:
    """Rust `check_forbidden_attr`: rejects `on*` handlers, forbidden attribute names, and forbidden
    URL schemes or functions in the value (after stripping whitespace and control bytes)."""
    var lower = name.copy()
    if _has_upper(name):
        work.lower = _fold_lower(name)
        lower = work.lower.copy()
    var local = _local_name(lower)
    var attrs = forbidden_attrs()
    if lower.startswith("on") or local.startswith("on") or lower in attrs or local in attrs:
        return _disallowed_attr(tag, name)

    # Every `forbidden_refs` entry contains `(`, `:` or `@`, so a value with none of them is safe.
    var vb = val.as_bytes()
    var special = False
    for b in vb:
        if b == 40 or b == 58 or b == 64:
            special = True
            break
    if not special:
        return SvgFail.none()

    # Strip ASCII whitespace and control bytes, and fold ASCII case, before the substring checks.
    var compact = List[UInt8]()
    for b in vb:
        if b == 32 or b < 32 or b == 127:
            continue
        if b >= 65 and b <= 90:
            compact.append(b + 32)
        else:
            compact.append(b)
    work.compact = String(unsafe_from_utf8=compact)
    var refs = forbidden_refs()
    for bad in refs:
        if bad in work.compact:
            return SvgFail(
                True,
                SvgDiagnosticKind.DisallowedReference,
                tag,
                name,
                "disallowed reference " + debug_str(bad) + " in attribute " + debug_str(name)
                + " on <" + tag + ">",
            )
    return SvgFail.none()


def check_svg_xmlns(tag: String, name: String, val: String, mut handled: Bool) -> SvgFail:
    """Rust `check_svg_xmlns`: `handled` is True when `name` is `xmlns` and the value is the SVG namespace."""
    handled = False
    if name != "xmlns":
        return SvgFail.none()
    if val != "http://www.w3.org/2000/svg":
        return bad_attr(tag, name, "invalid xmlns " + debug_str(val) + " on <" + tag + ">")
    handled = True
    return SvgFail.none()


def apply_presentation(
    tag: String,
    name: String,
    val: String,
    mut out: AttrBuf,
    mut nums: List[Float32],
    limits: SvgLimits,
) -> SvgFail:
    """Rust `apply_presentation`: an unknown presentation name is a disallowed attribute."""
    var r = validate_presentation_into(tag, name, val, out, nums, limits)
    if r[1]:
        return r[1]
    if r[0] == PresOutcome.Unknown:
        return _disallowed_attr(tag, name)
    return SvgFail.none()


def check_enum(tag: String, attr: String, val: String, ok: List[String]) -> SvgFail:
    """Rust `check_enum`: `val` after trimming must equal one of `ok`."""
    var t = String(val.strip())
    for a in ok:
        if t == a:
            return SvgFail.none()
    return bad_attr(tag, attr, "invalid " + attr + " " + debug_str(val) + " on <" + tag + ">")


def shape_num_attr(kind: ShapeKind, name: String) -> Tuple[Bool, String, Bool]:
    """Rust `shape_num_attr`: `(found, key, nonneg)` for a numeric geometry attribute of `kind`."""
    var circ_or_ell = kind == ShapeKind.Circle or kind == ShapeKind.Ellipse
    var ell_or_rect = kind == ShapeKind.Ellipse or kind == ShapeKind.Rect
    if circ_or_ell and (name == "cx" or name == "cy"):
        return (True, name.copy(), False)
    if kind == ShapeKind.Circle and name == "r":
        return (True, String("r"), True)
    if ell_or_rect and (name == "rx" or name == "ry"):
        return (True, name.copy(), True)
    if kind == ShapeKind.Rect and (name == "x" or name == "y"):
        return (True, name.copy(), False)
    if kind == ShapeKind.Rect and (name == "width" or name == "height"):
        return (True, name.copy(), True)
    if kind == ShapeKind.Line and (
        name == "x1" or name == "y1" or name == "x2" or name == "y2"
    ):
        return (True, name.copy(), False)
    return (False, String(), False)


def validate_root(
    raw_attrs: RawAttrBuf,
    mut pres: AttrBuf,
    mut work: WorkScratch,
    limits: SvgLimits,
    mut view_side: Float32,
    mut tx: Float32,
    mut ty: Float32,
) -> SvgFail:
    """Rust `validate_root` (the `<svg>` root). Writes the view side and the centering translation."""
    pres.clear()
    var has_view_box = False
    var vb: List[Float32] = [0.0, 0.0, 0.0, 0.0]
    var has_width = False
    var width: Float32 = 0.0
    var has_height = False
    var height: Float32 = 0.0
    var has_style = False
    var style = String()
    for i in range(raw_attrs.count()):
        var name = raw_attrs.names[i].copy()
        var val = raw_attrs.values[i].copy()
        var handled = False
        var xerr = check_svg_xmlns("svg", name, val, handled)
        if xerr:
            return xerr
        if handled:
            continue
        if name == "xmlns:xlink":
            if val != "http://www.w3.org/1999/xlink":
                return bad_attr("svg", name, "invalid xmlns:xlink " + debug_str(val) + " on <svg>")
            continue
        var ferr = check_forbidden_attr("svg", name, val, work)
        if ferr:
            return ferr

        if name == "viewBox":
            var perr = parse_numbers_into("svg", "viewBox", val, 8, work.nums)
            if perr:
                return perr
            if len(work.nums) != 4:
                return bad_attr("svg", "viewBox", "invalid viewBox " + debug_str(val) + " on <svg>")
            var x = work.nums[0]
            var y = work.nums[1]
            var w = work.nums[2]
            var h = work.nums[3]
            if (
                not (x >= -limits.max_view_dim and x <= limits.max_view_dim)
                or not (y >= -limits.max_view_dim and y <= limits.max_view_dim)
                or not (w >= limits.min_view_dim and w <= limits.max_view_dim)
                or not (h >= limits.min_view_dim and h <= limits.max_view_dim)
            ):
                return limit_attr(
                    "svg", "viewBox", "viewBox " + debug_str(val) + " out of bounds on <svg>"
                )
            vb = [x, y, w, h]
            has_view_box = True
        elif name == "width":
            var wr = parse_root_dim("width", val, limits)
            if wr[2]:
                return wr[2]
            width = wr[0]
            has_width = wr[1]
        elif name == "height":
            var hr = parse_root_dim("height", val, limits)
            if hr[2]:
                return hr[2]
            height = hr[0]
            has_height = hr[1]
        elif name == "x" or name == "y":
            var lr = parse_length("svg", name, val, -limits.max_view_dim, limits.max_view_dim)
            if lr[1]:
                return lr[1]
        elif name == "version":
            var ver: List[String] = ["1.0", "1.1", "2.0"]
            var verr = check_enum("svg", "version", val, ver)
            if verr:
                return verr
        elif name == "xml:space":
            var sp: List[String] = ["default", "preserve"]
            var serr = check_enum("svg", "xml:space", val, sp)
            if serr:
                return serr
        elif name == "overflow":
            var ov: List[String] = ["visible", "hidden", "auto", "scroll"]
            var oerr = check_enum("svg", "overflow", val, ov)
            if oerr:
                return oerr
        elif name == "preserveAspectRatio":
            var perr2 = validate_preserve_aspect_ratio(val)
            if perr2:
                return perr2
        elif name == "image-rendering":
            var ir: List[String] = ["auto", "optimizeSpeed", "optimizeQuality"]
            var ierr = check_enum("svg", "image-rendering", val, ir)
            if ierr:
                return ierr
        elif name == "text-rendering":
            var tr: List[String] = ["auto", "optimizeSpeed", "optimizeLegibility", "geometricPrecision"]
            var terr = check_enum("svg", "text-rendering", val, tr)
            if terr:
                return terr
        elif name == "style":
            has_style = True
            style = val.copy()
        elif (
            name == "id"
            or name == "class"
            or name == "role"
            or name == "aria-hidden"
            or name == "aria-label"
            or name == "focusable"
            or name == "tabindex"
        ):
            pass
        elif name.startswith("data-"):
            pass
        else:
            var pe = apply_presentation("svg", name, val, pres, work.nums, limits)
            if pe:
                return pe

    if has_style:
        var se = validate_safe_style("svg", style, pres, work.nums, limits)
        if se:
            return se

    var min_x: Float32 = 0.0
    var min_y: Float32 = 0.0
    var w_box: Float32
    var h_box: Float32
    if has_view_box:
        min_x = vb[0]
        min_y = vb[1]
        w_box = vb[2]
        h_box = vb[3]
    elif has_width and has_height:
        w_box = width
        h_box = height
    else:
        return SvgFail(
            True,
            SvgDiagnosticKind.InvalidValue,
            "svg",
            "",
            "SVG needs viewBox or numeric width and height",
        )
    var side = w_box if w_box > h_box else h_box
    var cx = -min_x + (side - w_box) * 0.5
    var cy = -min_y + (side - h_box) * 0.5
    if (
        not _finite32(side)
        or not _finite32(cx)
        or not _finite32(cy)
        or abs(cx) > limits.max_coord
        or abs(cy) > limits.max_coord
    ):
        return limit_attr(
            "svg", "viewBox", "viewBox centering translation exceeds coordinate bounds on <svg>"
        )
    view_side = side
    tx = cx
    ty = cy
    return SvgFail.none()


def validate_metadata(tag: String, raw_attrs: RawAttrBuf, mut work: WorkScratch) -> SvgFail:
    """Rust `validate_metadata`: fail-closed attributes on skipped `<title>` and `<desc>` elements."""
    for i in range(raw_attrs.count()):
        var name = raw_attrs.names[i].copy()
        var val = raw_attrs.values[i].copy()
        var handled = False
        var xerr = check_svg_xmlns(tag, name, val, handled)
        if xerr:
            return xerr
        if handled:
            continue
        var ferr = check_forbidden_attr(tag, name, val, work)
        if ferr:
            return ferr
        var allowed = (
            name == "id"
            or name == "class"
            or name == "lang"
            or name == "xml:lang"
            or name == "xml:space"
            or name == "role"
            or name == "aria-hidden"
            or name == "aria-label"
            or name.startswith("data-")
        )
        if not allowed:
            return _disallowed_attr(tag, name)
        if name == "xml:space":
            var sp: List[String] = ["default", "preserve"]
            var serr = check_enum(tag, "xml:space", val, sp)
            if serr:
                return serr
    return SvgFail.none()


def validate_group(
    raw_attrs: RawAttrBuf,
    parent_ctm: List[Float64],
    mut out: AttrBuf,
    mut work: WorkScratch,
    limits: SvgLimits,
    mut ctm: List[Float64],
) -> SvgFail:
    """Rust `validate_group`: writes the group's CTM (the parent CTM, or the composed `transform`)."""
    out.clear()
    ctm = parent_ctm.copy()
    var has_style = False
    var style = String()
    for i in range(raw_attrs.count()):
        var name = raw_attrs.names[i].copy()
        var val = raw_attrs.values[i].copy()
        var handled = False
        var xerr = check_svg_xmlns("g", name, val, handled)
        if xerr:
            return xerr
        if handled:
            continue
        var ferr = check_forbidden_attr("g", name, val, work)
        if ferr:
            return ferr
        if name == "transform":
            var buf = String()
            var tr = validate_transform_into("g", val, parent_ctm, limits, buf, work.nums)
            if tr[1]:
                return tr[1]
            ctm = tr[0].copy()
            out.set("transform", buf)
        elif name == "style":
            has_style = True
            style = val.copy()
        elif name == "id" or name == "class" or name == "role" or name == "aria-hidden" or name == "aria-label":
            pass
        elif name.startswith("data-"):
            pass
        else:
            var pe = apply_presentation("g", name, val, out, work.nums, limits)
            if pe:
                return pe
    if has_style:
        var se = validate_safe_style("g", style, out, work.nums, limits)
        if se:
            return se
    return SvgFail.none()


def validate_shape(
    kind: ShapeKind,
    raw_attrs: RawAttrBuf,
    parent_ctm: List[Float64],
    mut out: AttrBuf,
    mut work: WorkScratch,
    limits: SvgLimits,
    mut ctm: List[Float64],
) -> SvgFail:
    """Rust `validate_shape`: writes the shape's CTM (the parent CTM, or the composed `transform`)."""
    out.clear()
    var tag = shape_tag(kind)
    ctm = parent_ctm.copy()
    var has_d = False
    var has_points = False
    var has_style = False
    var style = String()
    for i in range(raw_attrs.count()):
        var name = raw_attrs.names[i].copy()
        var val = raw_attrs.values[i].copy()
        var handled = False
        var xerr = check_svg_xmlns(tag, name, val, handled)
        if xerr:
            return xerr
        if handled:
            continue
        var ferr = check_forbidden_attr(tag, name, val, work)
        if ferr:
            return ferr

        var sn = shape_num_attr(kind, name)
        if sn[0]:
            var key = sn[1].copy()
            var nr: Tuple[Float32, SvgFail]
            if sn[2]:
                nr = parse_nonneg(tag, key, val, limits)
            else:
                nr = parse_coord(tag, key, val, limits)
            if nr[1]:
                return nr[1]
            var nbuf = String()
            push_fmt_num(nbuf, nr[0])
            out.push(key, nbuf)
            continue

        if kind == ShapeKind.Path and name == "d":
            var path = validate_path_data(val, limits)
            if path[1]:
                return _fail_from_diag(path[1].take())
            out.push("d", path[0].copy())
            has_d = True
        elif (kind == ShapeKind.Polyline or kind == ShapeKind.Polygon) and name == "points":
            var pbuf = String()
            var perr = validate_points_into(tag, val, limits, pbuf, work.nums)
            if perr:
                return perr
            out.push("points", pbuf)
            has_points = True
        elif name == "transform":
            var tbuf = String()
            var tr = validate_transform_into(tag, val, parent_ctm, limits, tbuf, work.nums)
            if tr[1]:
                return tr[1]
            ctm = tr[0].copy()
            out.set("transform", tbuf)
        elif name == "pathLength":
            var pl = parse_finite(tag, "pathLength", val)
            if pl[1]:
                return pl[1]
            var n = pl[0]
            if not (n >= 0.0 and n <= 1e6) or n == 0.0:
                return bad_attr(
                    tag, "pathLength", "pathLength " + debug_str(val) + " out of bounds on <" + tag + ">"
                )
        elif name == "style":
            has_style = True
            style = val.copy()
        elif name == "id" or name == "class" or name == "role" or name == "aria-hidden" or name == "aria-label":
            pass
        elif name.startswith("data-"):
            pass
        else:
            var pe = apply_presentation(tag, name, val, out, work.nums, limits)
            if pe:
                return pe

    if has_style:
        var se = validate_safe_style(tag, style, out, work.nums, limits)
        if se:
            return se
    if kind == ShapeKind.Path and not has_d:
        return SvgFail(True, SvgDiagnosticKind.InvalidValue, tag, "", "<path> missing d attribute")
    if (kind == ShapeKind.Polyline or kind == ShapeKind.Polygon) and not has_points:
        return SvgFail(
            True,
            SvgDiagnosticKind.InvalidValue,
            tag,
            "",
            "<" + tag + "> missing points attribute",
        )
    return SvgFail.none()
