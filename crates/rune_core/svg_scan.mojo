# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raw XML byte checks shared by restricted SVG admission."""


def check_svg_control_bytes(raw: String) -> Optional[String]:
    """Return the upstream diagnostic when raw contains a disallowed XML 1.0 control byte."""
    var bytes = raw.as_bytes()
    var hex = "0123456789abcdef".as_bytes()
    for byte in bytes:
        if byte < 0x20 and byte != 0x09 and byte != 0x0A and byte != 0x0D:
            if byte == 0:
                return Optional[String]("SVG contains NUL byte")
            var message = String("SVG contains disallowed control byte 0x")
            message += String(unsafe_from_utf8=[hex[Int(byte >> 4)], hex[Int(byte & 0x0F)]])
            return Optional[String](message^)
    return None
