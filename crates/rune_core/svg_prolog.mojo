# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validation for the optional leading XML declaration in restricted SVG input."""
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


def _xml_ws(byte: UInt8) -> Bool:
    return byte == 0x20 or byte == 0x09 or byte == 0x0A or byte == 0x0C or byte == 0x0D


def _skip_ws(bytes: Span[UInt8, _], var at: Int) -> Int:
    while at < len(bytes) and _xml_ws(bytes[at]):
        at += 1
    return at


def _xml_decl_error(kind: SvgDiagnosticKind, message: String) -> Optional[SvgDiagnostic]:
    return Optional[SvgDiagnostic](SvgDiagnostic.new(kind, message))


def _eq_ascii_case_insensitive(left: String, right: String) -> Bool:
    var a = left.as_bytes()
    var b = right.as_bytes()
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        var byte = a[i]
        if 65 <= byte <= 90:
            byte += 32
        if byte != b[i]:
            return False
    return True


def validate_xml_declaration(pi: String) -> Optional[SvgDiagnostic]:
    """Validate the body of one leading `<?xml ...?>` processing instruction."""
    var bytes = pi.as_bytes()
    if len(bytes) < 4 or bytes[0] != 120 or bytes[1] != 109 or bytes[2] != 108 or not _xml_ws(bytes[3]):
        return _xml_decl_error(
            SvgDiagnosticKind.DisallowedProlog, "XML processing instruction is not allowed"
        )
    var at = 3
    var saw_version = False
    var saw_encoding = False
    var saw_standalone = False
    while True:
        var ws_start = at
        at = _skip_ws(bytes, at)
        if at >= len(bytes):
            break
        if at == ws_start:
            return _xml_decl_error(SvgDiagnosticKind.DisallowedProlog, "malformed XML declaration")
        var key_start = at
        while at < len(bytes) and not _xml_ws(bytes[at]) and bytes[at] != 61 and bytes[at] != 34 and bytes[at] != 39 and bytes[at] != 60 and bytes[at] != 62 and bytes[at] != 63:
            at += 1
        var key = String(unsafe_from_utf8=bytes[key_start:at])
        at = _skip_ws(bytes, at)
        if at >= len(bytes) or bytes[at] != 61:
            return _xml_decl_error(SvgDiagnosticKind.DisallowedProlog, "malformed XML declaration")
        at = _skip_ws(bytes, at + 1)
        if at >= len(bytes) or (bytes[at] != 34 and bytes[at] != 39):
            return _xml_decl_error(
                SvgDiagnosticKind.DisallowedProlog, "malformed XML declaration attribute"
            )
        var quote = bytes[at]
        at += 1
        var value_start = at
        while at < len(bytes) and bytes[at] != quote:
            at += 1
        if at >= len(bytes):
            return _xml_decl_error(
                SvgDiagnosticKind.MalformedXml, "unterminated XML declaration attribute"
            )
        var value = String(unsafe_from_utf8=bytes[value_start:at])
        at += 1
        if key == "version" and not saw_version and (value == "1.0" or value == "1.1"):
            saw_version = True
        elif key == "encoding" and not saw_encoding and (
            _eq_ascii_case_insensitive(value, "utf-8")
            or _eq_ascii_case_insensitive(value, "us-ascii")
            or _eq_ascii_case_insensitive(value, "ascii")
        ):
            saw_encoding = True
        elif key == "standalone" and not saw_standalone and (value == "yes" or value == "no"):
            saw_standalone = True
        else:
            var message = String("disallowed XML declaration parameter \"")
            message += key
            message += "\""
            return _xml_decl_error(SvgDiagnosticKind.DisallowedProlog, message)
    if not saw_version:
        return _xml_decl_error(SvgDiagnosticKind.DisallowedProlog, "XML declaration missing version")
    return None
