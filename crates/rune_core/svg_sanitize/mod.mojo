# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed hostile-SVG sanitizer driver for restricted plain-geometry icons.

Replacement notes (value-level, single-threaded; no closures, trait objects, threads or unwinding):
- `Result<_, SvgDiagnostic>` becomes `Tuple[Optional[X], Optional[SvgDiagnostic]]`; an internal
  step returns `Optional[SvgDiagnostic]` (None = admitted). Mojo 1.3 `raises` is not used for
  diagnostics.
- `Box<SvgDiagnostic>` and the `#[cold]` constructors become plain `SvgDiagnostic` values.
- `Token::{Text, Close, Open}` becomes `Token` with a `TokenKind` tag; end of input is the `eof` flag
  of `scanner_next_token`. Open-tag attributes are written straight into `scratch.raw_attrs`.
- Rust `TagKind::Shape(ShapeKind)` / `TagKind::Anim(AnimKind)` carry payloads upstream; here
  `TagKind` is payload-free and `TagClass` carries the `ShapeKind` / `AnimKind` next to it.
- `classify_tag` returns `Optional[TagClass]` (None = disallowed element).
- `with_sanitize_scratch` and the TLS checkout are replaced by a caller-owned `SanitizeScratch`
  (see `scratch.mojo`).
- The upstream `#[cfg(test)]` modules are not ported here (tests belong to a later step).
- Tokenizing uses the faithful `scan.mojo` Scanner (`scanner_next_token`), so error text matches Rust.
  `SvgFail` from the scan and validate helpers is converted by `_fail_to_diag`, which keeps
  document-level failures (empty element and attribute) as `None` element, as upstream does.
"""

from std.collections import List

from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SanitizedSvg, SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_scan import check_svg_control_bytes
from rune_core.svg_sanitize.shared_types_57_13 import (
    Scanner,
    Token,
    TokenKind,
    identity_ctm,
    push_fmt_num,
    validate_entities,
)
from rune_core.svg_sanitize.scratch import (
    AnimKind,
    AttrBuf,
    SanitizeScratch,
    ShapeKind,
    StackEntry,
    TagKind,
    checkout_sanitize_scratch,
)
from rune_core.svg_sanitize.values import SvgFail
from rune_core.svg_sanitize.validate.mod import (
    validate_group,
    validate_metadata,
    validate_root,
    validate_shape,
)
from rune_core.svg_sanitize.validate.anim import validate_anim
from rune_core.svg_sanitize.scan import emit_attr_buf, scanner_next_token


def _fail_to_diag(f: SvgFail) -> SvgDiagnostic:
    """Converts a scan or validate failure. Document-level failures carry an empty element and
    attribute name; they map to `SvgDiagnostic.new` (element None), not to `Some("")`."""
    if len(f.attribute.as_bytes()) > 0:
        return SvgDiagnostic.on_attribute(f.kind, f.element, f.attribute, f.message)
    if len(f.element.as_bytes()) > 0:
        return SvgDiagnostic.on_element(f.kind, f.element, f.message)
    return SvgDiagnostic.new(f.kind, f.message)


# Rust `PRESENTATION_ATTRS` (19 entries).
def presentation_attrs() -> List[String]:
    var out = List[String]()
    out.append("fill")
    out.append("stroke")
    out.append("stroke-width")
    out.append("stroke-linecap")
    out.append("stroke-linejoin")
    out.append("stroke-miterlimit")
    out.append("stroke-dasharray")
    out.append("stroke-dashoffset")
    out.append("fill-rule")
    out.append("clip-rule")
    out.append("opacity")
    out.append("fill-opacity")
    out.append("stroke-opacity")
    out.append("paint-order")
    out.append("shape-rendering")
    out.append("vector-effect")
    out.append("visibility")
    out.append("display")
    out.append("color")
    return out^


@fieldwise_init
struct TagClass(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `classify_tag` result. `shape` is meaningful only when `kind == TagKind.Shape`,
    `anim` only when `kind == TagKind.Anim`."""

    var name: String
    var kind: TagKind
    var shape: ShapeKind
    var anim: AnimKind


def classify_tag(name: String) -> Optional[TagClass]:
    """Rust `classify_tag`: exact unprefixed allowlist; None for every other element."""
    if name == "svg":
        return Optional[TagClass](TagClass("svg", TagKind.Svg, ShapeKind.Path, AnimKind.Set))
    if name == "g":
        return Optional[TagClass](TagClass("g", TagKind.Group, ShapeKind.Path, AnimKind.Set))
    if name == "path":
        return Optional[TagClass](TagClass("path", TagKind.Shape, ShapeKind.Path, AnimKind.Set))
    if name == "circle":
        return Optional[TagClass](TagClass("circle", TagKind.Shape, ShapeKind.Circle, AnimKind.Set))
    if name == "ellipse":
        return Optional[TagClass](TagClass("ellipse", TagKind.Shape, ShapeKind.Ellipse, AnimKind.Set))
    if name == "rect":
        return Optional[TagClass](TagClass("rect", TagKind.Shape, ShapeKind.Rect, AnimKind.Set))
    if name == "line":
        return Optional[TagClass](TagClass("line", TagKind.Shape, ShapeKind.Line, AnimKind.Set))
    if name == "polyline":
        return Optional[TagClass](TagClass("polyline", TagKind.Shape, ShapeKind.Polyline, AnimKind.Set))
    if name == "polygon":
        return Optional[TagClass](TagClass("polygon", TagKind.Shape, ShapeKind.Polygon, AnimKind.Set))
    if name == "animate":
        return Optional[TagClass](TagClass("animate", TagKind.Anim, ShapeKind.Path, AnimKind.Animate))
    if name == "animateTransform":
        return Optional[TagClass](
            TagClass("animateTransform", TagKind.Anim, ShapeKind.Path, AnimKind.AnimateTransform)
        )
    if name == "set":
        return Optional[TagClass](TagClass("set", TagKind.Anim, ShapeKind.Path, AnimKind.Set))
    if name == "title":
        return Optional[TagClass](TagClass("title", TagKind.Skip, ShapeKind.Path, AnimKind.Set))
    if name == "desc":
        return Optional[TagClass](TagClass("desc", TagKind.Skip, ShapeKind.Path, AnimKind.Set))
    return None


def _is_blank(text: String) -> Bool:
    """Rust `txt.trim().is_empty()` for XML text (ASCII whitespace)."""
    for b in text.as_bytes():
        if not (b == 0x20 or b == 0x09 or b == 0x0A or b == 0x0D):
            return False
    return True


def _parse_f64_strict(raw: String) -> Optional[Float64]:
    """Rust `str::parse::<f32>` for plain decimal text: optional sign, digits, optional fraction and
    exponent. Not ported: `inf` / `nan` spellings (they never compare below 1 here)."""
    var b = raw.as_bytes()
    var n = len(b)
    var i = 0
    var neg = False
    if i < n and (b[i] == 0x2B or b[i] == 0x2D):
        neg = b[i] == 0x2D
        i += 1
    var value: Float64 = 0.0
    var digits = 0
    while i < n and b[i] >= 0x30 and b[i] <= 0x39:
        value = value * 10.0 + Float64(Int(b[i]) - 0x30)
        digits += 1
        i += 1
    if i < n and b[i] == 0x2E:
        i += 1
        var frac: Float64 = 0.1
        while i < n and b[i] >= 0x30 and b[i] <= 0x39:
            value += Float64(Int(b[i]) - 0x30) * frac
            frac *= 0.1
            digits += 1
            i += 1
    if digits == 0:
        return None
    if i < n and (b[i] == 0x65 or b[i] == 0x45):
        i += 1
        var exp_neg = False
        if i < n and (b[i] == 0x2B or b[i] == 0x2D):
            exp_neg = b[i] == 0x2D
            i += 1
        var exp = 0
        var exp_digits = 0
        while i < n and b[i] >= 0x30 and b[i] <= 0x39:
            exp = exp * 10 + (Int(b[i]) - 0x30)
            exp_digits += 1
            i += 1
        if exp_digits == 0:
            return None
        for _ in range(exp):
            value = value * 10.0 if not exp_neg else value / 10.0
    if i != n:
        return None
    return -value if neg else value


def has_translucent_opacity(attrs: AttrBuf) -> Bool:
    """Rust `has_translucent_opacity`: `opacity` parses as f32 and is below 1."""
    var value = attrs.get("opacity")
    if not value:
        return False
    var parsed = _parse_f64_strict(value.value())
    if not parsed:
        return False
    return parsed.value() < 1.0


def check_control_bytes(raw: String) -> Optional[SvgDiagnostic]:
    """Rust `check_control_bytes` (the Mojo scan helper returns the message)."""
    var message = check_svg_control_bytes(raw)
    if message:
        return Optional[SvgDiagnostic](SvgDiagnostic.new(SvgDiagnosticKind.MalformedXml, message.value()))
    return None


def sanitize_svg(raw: String, limits: SvgLimits) -> Tuple[Optional[SanitizedSvg], Optional[SvgDiagnostic]]:
    """Rust `sanitize_svg`: admits `raw` against `limits` or returns the first diagnostic."""
    if len(raw.as_bytes()) == 0:
        return (None, SvgDiagnostic.new(SvgDiagnosticKind.Empty, "empty SVG"))
    if UInt(len(raw.as_bytes())) > limits.max_svg_bytes:
        return (
            None,
            SvgDiagnostic.new(
                SvgDiagnosticKind.LimitExceeded,
                "SVG size "
                + String(len(raw.as_bytes()))
                + " bytes exceeds "
                + String(limits.max_svg_bytes)
                + " byte limit",
            ),
        )
    var control = check_control_bytes(raw)
    if control:
        return (None, control.take())
    var scratch = checkout_sanitize_scratch()
    return sanitize_svg_with_scratch(raw, limits, scratch)


def admit_icon_svg(raw: String) -> Tuple[Optional[SanitizedSvg], Optional[SvgDiagnostic]]:
    """Rust `admit_icon_svg`: `sanitize_svg` with `SvgLimits.DEFAULT_ICON`."""
    return sanitize_svg(raw, SvgLimits.default())


def sanitize_svg_with_scratch(
    raw: String, limits: SvgLimits, mut scratch: SanitizeScratch
) -> Tuple[Optional[SanitizedSvg], Optional[SvgDiagnostic]]:
    """Rust `sanitize_svg_with_scratch`: the single-pass token loop."""
    var parser = Scanner.new(raw, Int(limits.max_attrs_per_tag))
    scratch.stack.clear()
    var elements: UInt = 0
    var shapes: UInt = 0
    var layers: UInt = 0
    var animations: UInt = 0
    var saw_root = False
    var view_side: Float32 = 16.0
    var wrap_open = False
    var body = String()
    var token = Token.text("")
    var eof = False

    while True:
        var scan_err = scanner_next_token(parser, scratch.raw_attrs, token, eof)
        if scan_err:
            return (None, Optional[SvgDiagnostic](_fail_to_diag(scan_err)))
        if eof:
            break

        if token.kind == TokenKind.Text:
            var top_is_skip = len(scratch.stack) > 0 and scratch.stack[len(scratch.stack) - 1].kind == TagKind.Skip
            if top_is_skip:
                var ent_err = validate_entities(token.name)
                if ent_err:
                    return (None, ent_err.take())
            elif not _is_blank(token.name):
                return (None, SvgDiagnostic.new(SvgDiagnosticKind.InvalidValue, "unexpected text content in SVG"))

        elif token.kind == TokenKind.Close:
            var name = token.name.copy()
            if len(scratch.stack) == 0:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.MalformedXml, name, "unmatched closing tag </" + name + ">"
                    ),
                )
            var entry = scratch.stack.pop()
            if entry.name != name:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.MalformedXml,
                        name,
                        "mismatched closing tag </" + name + "> (expected </" + entry.name + ">)",
                    ),
                )
            if entry.kind == TagKind.Svg:
                if wrap_open:
                    body += "</g>"
                    wrap_open = False
            elif entry.kind == TagKind.Skip:
                pass
            else:
                body += "</" + name + ">"

        else:
            # Open tag. Upstream `Token::Open { name, self_closing }`.
            var name = token.name.copy()
            var self_closing = token.self_closing

            var top_is_skip = len(scratch.stack) > 0 and scratch.stack[len(scratch.stack) - 1].kind == TagKind.Skip
            if top_is_skip:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.DisallowedElement,
                        name,
                        "nested element <" + name + "> inside metadata tag",
                    ),
                )
            var cls = classify_tag(name)
            if not cls:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.DisallowedElement, name, "disallowed element <" + name + ">"
                    ),
                )
            var tag = cls.take()
            var canon_name = tag.name.copy()
            var kind = tag.kind

            if not saw_root:
                if kind != TagKind.Svg:
                    return (
                        None,
                        SvgDiagnostic.on_element(
                            SvgDiagnosticKind.DisallowedElement,
                            name,
                            "root element must be <svg>, got <" + name + ">",
                        ),
                    )
                saw_root = True
            elif len(scratch.stack) == 0:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.MalformedXml, name, "trailing element <" + name + "> after </svg>"
                    ),
                )
            elif kind == TagKind.Svg:
                return (
                    None,
                    SvgDiagnostic.on_element(SvgDiagnosticKind.DisallowedElement, name, "nested <svg> is not allowed"),
                )

            elements += 1
            if elements > limits.max_elements:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.LimitExceeded,
                        name,
                        "SVG exceeds element limit (" + String(limits.max_elements) + ")",
                    ),
                )
            var parent_kind = scratch.stack[len(scratch.stack) - 1].kind if len(scratch.stack) > 0 else TagKind.Svg
            if len(scratch.stack) > 0 and parent_kind == TagKind.Anim:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.DisallowedElement,
                        name,
                        "nested element <" + name + "> inside animation tag",
                    ),
                )
            if len(scratch.stack) > 0 and parent_kind == TagKind.Shape and not (kind == TagKind.Anim or kind == TagKind.Skip):
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.DisallowedElement,
                        name,
                        "nested element <" + name + "> inside shape tag",
                    ),
                )
            var open_count = len(scratch.stack) + (1 if wrap_open else 0) + (0 if self_closing else 1)
            if UInt(open_count) > limits.max_depth:
                return (
                    None,
                    SvgDiagnostic.on_element(
                        SvgDiagnosticKind.LimitExceeded,
                        name,
                        "SVG exceeds nesting depth limit (" + String(limits.max_depth) + ")",
                    ),
                )

            if kind == TagKind.Svg:
                var tx: Float32 = 0.0
                var ty: Float32 = 0.0
                var root_err = validate_root(
                    scratch.raw_attrs, scratch.out_attrs, scratch.work, limits, view_side, tx, ty
                )
                if root_err:
                    return (None, _fail_to_diag(root_err))
                if not self_closing:
                    var need_tx = abs(tx) > 1e-4 or abs(ty) > 1e-4
                    if need_tx or not scratch.out_attrs.is_empty():
                        if UInt(2) > limits.max_depth:
                            return (
                                None,
                                SvgDiagnostic.on_element(
                                    SvgDiagnosticKind.LimitExceeded,
                                    name,
                                    "SVG exceeds nesting depth limit (" + String(limits.max_depth) + ")",
                                ),
                            )
                        if has_translucent_opacity(scratch.out_attrs):
                            layers += 1
                            if layers > limits.max_layers:
                                return (
                                    None,
                                    SvgDiagnostic.on_element(
                                        SvgDiagnosticKind.LimitExceeded,
                                        name,
                                        "SVG exceeds opacity layer limit (" + String(limits.max_layers) + ")",
                                    ),
                                )
                        body += "<g"
                        if need_tx:
                            body += ' transform="translate('
                            push_fmt_num(body, tx)
                            body += " "
                            push_fmt_num(body, ty)
                            body += ')"'
                        emit_attr_buf(body, scratch.out_attrs)
                        body += ">"
                        wrap_open = True
                    var root_ctm = identity_ctm()
                    if need_tx:
                        root_ctm = [Float64(1.0), 0.0, 0.0, 1.0, Float64(tx), Float64(ty)]
                    scratch.stack.append(StackEntry(canon_name, kind, root_ctm^))

            elif kind == TagKind.Skip:
                var meta = validate_metadata(name, scratch.raw_attrs, scratch.work)
                if meta:
                    return (None, _fail_to_diag(meta))
                var ctm = scratch.stack[len(scratch.stack) - 1].ctm.copy() if len(scratch.stack) > 0 else identity_ctm()
                if not self_closing:
                    scratch.stack.append(StackEntry(canon_name, kind, ctm^))

            elif kind == TagKind.Group:
                var parent_ctm = scratch.stack[len(scratch.stack) - 1].ctm.copy() if len(scratch.stack) > 0 else identity_ctm()
                var ctm = identity_ctm()
                var grp_err = validate_group(scratch.raw_attrs, parent_ctm, scratch.out_attrs, scratch.work, limits, ctm)
                if grp_err:
                    return (None, _fail_to_diag(grp_err))
                if has_translucent_opacity(scratch.out_attrs):
                    layers += 1
                    if layers > limits.max_layers:
                        return (
                            None,
                            SvgDiagnostic.on_element(
                                SvgDiagnosticKind.LimitExceeded,
                                name,
                                "SVG exceeds opacity layer limit (" + String(limits.max_layers) + ")",
                            ),
                        )
                body += "<g"
                emit_attr_buf(body, scratch.out_attrs)
                if self_closing:
                    body += "/>"
                else:
                    body += ">"
                    scratch.stack.append(StackEntry(canon_name, kind, ctm^))

            elif kind == TagKind.Shape:
                shapes += 1
                if shapes > limits.max_shapes:
                    return (
                        None,
                        SvgDiagnostic.on_element(
                            SvgDiagnosticKind.LimitExceeded,
                            name,
                            "SVG exceeds shape limit (" + String(limits.max_shapes) + ")",
                        ),
                    )
                var parent_ctm = scratch.stack[len(scratch.stack) - 1].ctm.copy() if len(scratch.stack) > 0 else identity_ctm()
                var ctm = identity_ctm()
                var shp_err = validate_shape(
                    tag.shape, scratch.raw_attrs, parent_ctm, scratch.out_attrs, scratch.work, limits, ctm
                )
                if shp_err:
                    return (None, _fail_to_diag(shp_err))
                body += "<" + name
                emit_attr_buf(body, scratch.out_attrs)
                if self_closing:
                    body += "/>"
                else:
                    body += ">"
                    scratch.stack.append(StackEntry(canon_name, kind, ctm^))

            else:
                # TagKind.Anim
                var parent_ok = len(scratch.stack) > 0 and (
                    scratch.stack[len(scratch.stack) - 1].kind == TagKind.Group
                    or scratch.stack[len(scratch.stack) - 1].kind == TagKind.Shape
                )
                if not parent_ok:
                    return (
                        None,
                        SvgDiagnostic.on_element(
                            SvgDiagnosticKind.InvalidValue,
                            name,
                            "animation <" + name + "> must sit inside a shape or group",
                        ),
                    )
                animations += 1
                if animations > limits.max_animations:
                    return (
                        None,
                        SvgDiagnostic.on_element(
                            SvgDiagnosticKind.LimitExceeded,
                            name,
                            "SVG exceeds animation limit (" + String(limits.max_animations) + ")",
                        ),
                    )
                var anim_err = validate_anim(tag.anim, scratch.raw_attrs, scratch.out_attrs, scratch.work, limits)
                if anim_err:
                    return (None, _fail_to_diag(anim_err))
                var ctm = scratch.stack[len(scratch.stack) - 1].ctm.copy() if len(scratch.stack) > 0 else identity_ctm()
                body += "<" + name
                emit_attr_buf(body, scratch.out_attrs)
                if self_closing:
                    body += "/>"
                else:
                    body += ">"
                    scratch.stack.append(StackEntry(canon_name, kind, ctm^))

        if UInt(len(body.as_bytes())) > limits.max_output_bytes:
            return (
                None,
                SvgDiagnostic.new(
                    SvgDiagnosticKind.LimitExceeded,
                    "sanitized SVG body "
                    + String(len(body.as_bytes()))
                    + " bytes exceeds "
                    + String(limits.max_output_bytes)
                    + " byte limit",
                ),
            )

    if not saw_root or len(scratch.stack) > 0:
        return (None, SvgDiagnostic.new(SvgDiagnosticKind.MalformedXml, "incomplete SVG document"))
    if shapes == 0:
        return (None, SvgDiagnostic.new(SvgDiagnosticKind.InvalidValue, "SVG draws no geometry"))
    var is_color = ('fill="#' in body) or ('stroke="#' in body) or ('stop-color="#' in body)
    return (
        Optional[SanitizedSvg](SanitizedSvg(view_side, body^, animations > 0, is_color)),
        None,
    )
