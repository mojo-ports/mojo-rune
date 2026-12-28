# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/validate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Attribute admission for SVG title and description metadata elements."""
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


def _starts_with(raw: String, prefix: String) -> Bool:
    var bytes = raw.as_bytes()
    var pattern = prefix.as_bytes()
    if len(bytes) < len(pattern):
        return False
    for i in range(len(pattern)):
        if bytes[i] != pattern[i]:
            return False
    return True


def validate_svg_metadata_attribute(
    tag: String, name: String, value: String
) -> Optional[SvgDiagnostic]:
    if name == "xmlns":
        if value == "http://www.w3.org/2000/svg":
            return None
        var message = String("invalid xmlns \"")
        message += value
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, tag, name, message)
        )
    var allowed = (
        name == "id" or name == "class" or name == "lang" or name == "xml:lang"
        or name == "xml:space" or name == "role" or name == "aria-hidden" or name == "aria-label"
        or _starts_with(name, "data-")
    )
    if not allowed:
        var message = String("disallowed attribute \"")
        message += name
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.DisallowedAttribute, tag, name, message)
        )
    if name == "xml:space" and value != "default" and value != "preserve":
        var message = String("invalid xml:space \"")
        message += value
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, tag, name, message)
        )
    return None
