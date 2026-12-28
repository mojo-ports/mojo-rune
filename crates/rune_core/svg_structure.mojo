# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Restricted element, nesting, and document-level SVG validation."""
from rune_core.svg_element import SvgTagCategory, SvgTagKind, classify_svg_element, disallowed_svg_element
from rune_core.svg_attribute_safety import validate_svg_attribute_safety
from rune_core.svg_entities import validate_svg_entities
from rune_core.svg_limits import SvgLimits
from rune_core.svg_metadata import validate_svg_metadata_attribute
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_scan import check_svg_control_bytes
from rune_core.svg_scanner import SvgAttribute, SvgScanner, SvgToken, SvgTokenKind
from rune_core.svg_shape_numbers import (
    validate_svg_points, validate_svg_shape_number, validate_svg_view_box,
)


def _error(kind: SvgDiagnosticKind, message: String) -> Optional[SvgDiagnostic]:
    return Optional[SvgDiagnostic](SvgDiagnostic.new(kind, message))


def _element_error(
    kind: SvgDiagnosticKind, name: String, message: String
) -> Optional[SvgDiagnostic]:
    return Optional[SvgDiagnostic](SvgDiagnostic.on_element(kind, name, message))


def validate_svg_structure(raw: String, limits: SvgLimits) -> Optional[SvgDiagnostic]:
    """Check XML structure and restricted element placement before geometry validation."""
    if raw.byte_length() == 0:
        return _error(SvgDiagnosticKind.Empty, "empty SVG")
    if raw.byte_length() > Int(limits.max_svg_bytes):
        var message = String("SVG size ")
        message += String(raw.byte_length())
        message += " bytes exceeds "
        message += String(limits.max_svg_bytes)
        message += " byte limit"
        return _error(SvgDiagnosticKind.LimitExceeded, message)
    var control_error = check_svg_control_bytes(raw)
    if control_error:
        return _error(SvgDiagnosticKind.MalformedXml, control_error.value())

    var scanner = SvgScanner.new(raw, limits.max_attrs_per_tag)
    var token = SvgToken(SvgTokenKind.End, "", "", False, List[SvgAttribute]())
    var stack_names = List[String]()
    var stack_kinds = List[SvgTagCategory]()
    var saw_root = False
    var elements: UInt = 0
    var shapes: UInt = 0
    var animations: UInt = 0
    while True:
        var scan_error = scanner.next_token(token)
        if scan_error:
            return scan_error^
        if token.kind == SvgTokenKind.End:
            break
        if token.kind == SvgTokenKind.Text:
            if len(stack_kinds) > 0 and stack_kinds[len(stack_kinds) - 1] == SvgTagCategory.Skip:
                var entity_error = validate_svg_entities(token.text)
                if entity_error:
                    var message = entity_error.value()
                    var entity_kind = (
                        SvgDiagnosticKind.MalformedXml
                        if message == "malformed XML entity"
                        else SvgDiagnosticKind.DisallowedEntity
                    )
                    return _error(entity_kind, message)
            elif not _only_xml_whitespace(token.text):
                return _error(SvgDiagnosticKind.InvalidValue, "unexpected text content in SVG")
            continue
        if token.kind == SvgTokenKind.Close:
            if len(stack_names) == 0:
                var message = String("unmatched closing tag </")
                message += token.name
                message += ">"
                return _element_error(SvgDiagnosticKind.MalformedXml, token.name, message)
            var expected = stack_names[len(stack_names) - 1]
            if expected != token.name:
                var message = String("mismatched closing tag </")
                message += token.name
                message += "> (expected </"
                message += expected
                message += ">)"
                return _element_error(SvgDiagnosticKind.MalformedXml, token.name, message)
            _ = stack_names.pop()
            _ = stack_kinds.pop()
            continue

        if len(stack_kinds) > 0 and stack_kinds[len(stack_kinds) - 1] == SvgTagCategory.Skip:
            var message = String("nested element <")
            message += token.name
            message += "> inside metadata tag"
            return _element_error(SvgDiagnosticKind.DisallowedElement, token.name, message)
        var classified = classify_svg_element(token.name)
        if not classified:
            var diagnostic = disallowed_svg_element(token.name)
            return Optional[SvgDiagnostic](diagnostic^)
        var kind = classified.value()
        var category = kind.category()
        if not saw_root:
            if category != SvgTagCategory.Root:
                var message = String("root element must be <svg>, got <")
                message += token.name
                message += ">"
                return _element_error(SvgDiagnosticKind.DisallowedElement, token.name, message)
            saw_root = True
        elif len(stack_names) == 0:
            var message = String("trailing element <")
            message += token.name
            message += "> after </svg>"
            return _element_error(SvgDiagnosticKind.MalformedXml, token.name, message)
        elif category == SvgTagCategory.Root:
            return _element_error(
                SvgDiagnosticKind.DisallowedElement, token.name, "nested <svg> is not allowed"
            )

        elements += 1
        if elements > limits.max_elements:
            var message = String("SVG exceeds element limit (")
            message += String(limits.max_elements)
            message += ")"
            return _element_error(SvgDiagnosticKind.LimitExceeded, token.name, message)
        if len(stack_kinds) > 0 and stack_kinds[len(stack_kinds) - 1] == SvgTagCategory.Animation:
            var message = String("nested element <")
            message += token.name
            message += "> inside animation tag"
            return _element_error(SvgDiagnosticKind.DisallowedElement, token.name, message)
        if len(stack_kinds) > 0 and stack_kinds[len(stack_kinds) - 1] == SvgTagCategory.Shape:
            if category != SvgTagCategory.Animation and category != SvgTagCategory.Skip:
                var message = String("nested element <")
                message += token.name
                message += "> inside shape tag"
                return _element_error(SvgDiagnosticKind.DisallowedElement, token.name, message)
        if len(stack_names) + (0 if token.self_closing else 1) > Int(limits.max_depth):
            var message = String("SVG exceeds nesting depth limit (")
            message += String(limits.max_depth)
            message += ")"
            return _element_error(SvgDiagnosticKind.LimitExceeded, token.name, message)
        if category == SvgTagCategory.Shape:
            shapes += 1
            if shapes > limits.max_shapes:
                var message = String("SVG exceeds shape limit (")
                message += String(limits.max_shapes)
                message += ")"
                return _element_error(SvgDiagnosticKind.LimitExceeded, token.name, message)
        elif category == SvgTagCategory.Animation:
            if len(stack_kinds) == 0 or (
                stack_kinds[len(stack_kinds) - 1] != SvgTagCategory.Shape
                and stack_kinds[len(stack_kinds) - 1] != SvgTagCategory.Group
            ):
                var message = String("animation <")
                message += token.name
                message += "> must sit inside a shape or group"
                return _element_error(SvgDiagnosticKind.InvalidValue, token.name, message)
            animations += 1
            if animations > limits.max_animations:
                var message = String("SVG exceeds animation limit (")
                message += String(limits.max_animations)
                message += ")"
                return _element_error(SvgDiagnosticKind.LimitExceeded, token.name, message)
        var has_points = False
        for attr in token.attrs:
            var attr_error = validate_svg_attribute_safety(token.name, attr.name, attr.value)
            if attr_error:
                return attr_error^
            if category == SvgTagCategory.Skip:
                var metadata_error = validate_svg_metadata_attribute(
                    token.name, attr.name, attr.value
                )
                if metadata_error:
                    return metadata_error^
            var numeric = _shape_numeric_attribute(kind, attr.name)
            if numeric:
                var number_error = validate_svg_shape_number(
                    token.name, attr.name, attr.value, limits, numeric.value()
                )
                if number_error:
                    return number_error^
            if (kind == SvgTagKind.Polyline or kind == SvgTagKind.Polygon) and attr.name == "points":
                var points_error = validate_svg_points(token.name, attr.value, limits)
                if points_error:
                    return points_error^
                has_points = True
            if kind == SvgTagKind.Svg and attr.name == "viewBox":
                var view_box_error = validate_svg_view_box(attr.value, limits)
                if view_box_error:
                    return view_box_error^
        if (kind == SvgTagKind.Polyline or kind == SvgTagKind.Polygon) and not has_points:
            var message = String("<")
            message += token.name
            message += "> missing points attribute"
            return _element_error(SvgDiagnosticKind.InvalidValue, token.name, message)
        if not token.self_closing:
            stack_names.append(token.name.copy())
            stack_kinds.append(category)

    if not saw_root or len(stack_names) > 0:
        return _error(SvgDiagnosticKind.MalformedXml, "incomplete SVG document")
    if shapes == 0:
        return _error(SvgDiagnosticKind.InvalidValue, "SVG draws no geometry")
    return None


def _only_xml_whitespace(text: String) -> Bool:
    for byte in text.as_bytes():
        if byte != 0x20 and byte != 0x09 and byte != 0x0A and byte != 0x0C and byte != 0x0D:
            return False
    return True


def _shape_numeric_attribute(kind: SvgTagKind, attr: String) -> Optional[Bool]:
    match kind:
        case SvgTagKind.Circle:
            if attr == "cx" or attr == "cy":
                return Optional[Bool](False)
            if attr == "r":
                return Optional[Bool](True)
        case SvgTagKind.Ellipse:
            if attr == "cx" or attr == "cy":
                return Optional[Bool](False)
            if attr == "rx" or attr == "ry":
                return Optional[Bool](True)
        case SvgTagKind.Rect:
            if attr == "x" or attr == "y":
                return Optional[Bool](False)
            if attr == "width" or attr == "height" or attr == "rx" or attr == "ry":
                return Optional[Bool](True)
        case SvgTagKind.Line:
            if attr == "x1" or attr == "y1" or attr == "x2" or attr == "y2":
                return Optional[Bool](False)
        case _:
            pass
    return None
