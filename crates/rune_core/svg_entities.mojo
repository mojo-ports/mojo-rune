# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fail-closed validation for XML entity references in restricted SVG input."""


def validate_svg_entities(raw: String) -> Optional[String]:
    """Return the upstream diagnostic message for the first unsupported entity, if any.

    Only the five predefined XML entities are accepted. Numeric references and named entities
    declared by a DTD are rejected by the restricted SVG format.
    """
    var bytes = raw.as_bytes()
    var at = 0
    while at < len(bytes):
        if bytes[at] != 38:
            at += 1
            continue
        var semi = at + 1
        while semi < len(bytes) and bytes[semi] != 59:
            semi += 1
        if semi == len(bytes):
            return Optional[String]("malformed XML entity")
        var entity = String(unsafe_from_utf8=bytes[at + 1:semi])
        if entity != "amp" and entity != "lt" and entity != "gt" and entity != "quot" and entity != "apos":
            var message = String("disallowed XML entity &")
            message += entity
            message += ";"
            return Optional[String](message^)
        at = semi + 1
    return None
