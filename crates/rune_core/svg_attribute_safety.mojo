# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/validate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed attribute-name and reference checks for restricted SVG."""
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


def _ascii_lower(raw: String) -> String:
    var bytes = raw.as_bytes()
    var out = List[UInt8]()
    for byte in bytes:
        out.append(byte + 32 if 65 <= byte <= 90 else byte)
    return String(unsafe_from_utf8=out)


def _compact_ascii_lower(raw: String) -> String:
    var out = List[UInt8]()
    for byte in raw.as_bytes():
        if byte <= 0x20 or byte == 0x7F:
            continue
        out.append(byte + 32 if 65 <= byte <= 90 else byte)
    return String(unsafe_from_utf8=out)


def _starts_with(raw: String, prefix: String) -> Bool:
    var bytes = raw.as_bytes()
    var pattern = prefix.as_bytes()
    if len(bytes) < len(pattern):
        return False
    for i in range(len(pattern)):
        if bytes[i] != pattern[i]:
            return False
    return True


def _contains(raw: String, pattern: String) -> Bool:
    var bytes = raw.as_bytes()
    var needle = pattern.as_bytes()
    if len(needle) == 0:
        return True
    if len(bytes) < len(needle):
        return False
    for start in range(len(bytes) - len(needle) + 1):
        var same = True
        for i in range(len(needle)):
            if bytes[start + i] != needle[i]:
                same = False
                break
        if same:
            return True
    return False


def _forbidden_attr(name: String, local: String) -> Bool:
    return (
        _starts_with(name, "on") or _starts_with(local, "on")
        or name == "href" or name == "src" or name == "action" or name == "formaction"
        or name == "data" or name == "poster" or name == "background" or name == "dynsrc"
        or name == "lowsrc" or name == "filter" or name == "clip-path" or name == "clippath"
        or name == "mask" or name == "marker" or name == "marker-start"
        or name == "marker-mid" or name == "marker-end"
        or local == "href" or local == "src" or local == "action" or local == "formaction"
        or local == "data" or local == "poster" or local == "background" or local == "dynsrc"
        or local == "lowsrc" or local == "filter" or local == "clip-path" or local == "clippath"
        or local == "mask" or local == "marker" or local == "marker-start"
        or local == "marker-mid" or local == "marker-end"
    )


def validate_svg_attribute_safety(
    tag: String, name: String, value: String
) -> Optional[SvgDiagnostic]:
    """Reject event/reference attribute names and obfuscated active URL values."""
    var lower = _ascii_lower(name)
    var local = lower
    var bytes = lower.as_bytes()
    var colon = -1
    for i in range(len(bytes)):
        if bytes[i] == 58:
            colon = i
    if colon >= 0:
        local = String(unsafe_from_utf8=bytes[colon + 1:])
    if _forbidden_attr(lower, local):
        var message = String("disallowed attribute \"")
        message += name
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.DisallowedAttribute, tag, name, message)
        )
    var compact = _compact_ascii_lower(value)
    var forbidden = ""
    if _contains(compact, "url("):
        forbidden = "url("
    elif _contains(compact, "javascript:"):
        forbidden = "javascript:"
    elif _contains(compact, "vbscript:"):
        forbidden = "vbscript:"
    elif _contains(compact, "data:"):
        forbidden = "data:"
    elif _contains(compact, "http:"):
        forbidden = "http:"
    elif _contains(compact, "https:"):
        forbidden = "https:"
    elif _contains(compact, "file:"):
        forbidden = "file:"
    elif _contains(compact, "ftp:"):
        forbidden = "ftp:"
    elif _contains(compact, "blob:"):
        forbidden = "blob:"
    elif _contains(compact, "filesystem:"):
        forbidden = "filesystem:"
    elif _contains(compact, "about:"):
        forbidden = "about:"
    elif _contains(compact, "ws:"):
        forbidden = "ws:"
    elif _contains(compact, "wss:"):
        forbidden = "wss:"
    elif _contains(compact, "expression("):
        forbidden = "expression("
    elif _contains(compact, "@import"):
        forbidden = "@import"
    if forbidden != "":
        var message = String("disallowed reference \"")
        message += forbidden
        message += "\" in attribute \""
        message += name
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.DisallowedReference, tag, name, message)
        )
    return None
