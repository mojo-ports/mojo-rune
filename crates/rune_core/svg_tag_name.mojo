# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XML name scanning primitives for the restricted SVG tokenizer."""


@fieldwise_init
struct SvgTagNameScan(Copyable, ImplicitlyCopyable, Equatable):
    var end: Int
    var valid: Bool


def _tag_stop(byte: UInt8) -> Bool:
    return (
        byte == 0x20 or byte == 0x09 or byte == 0x0A or byte == 0x0C or byte == 0x0D
        or byte == 47 or byte == 60 or byte == 61 or byte == 62 or byte == 34 or byte == 39
    )


def _xml_name_start(byte: UInt8) -> Bool:
    return (65 <= byte <= 90) or (97 <= byte <= 122) or byte == 95


def _xml_name_cont(byte: UInt8) -> Bool:
    return (
        (65 <= byte <= 90) or (97 <= byte <= 122) or (48 <= byte <= 57)
        or byte == 45 or byte == 95 or byte == 58 or byte == 46
    )


def scan_svg_tag_name(raw: String, start: Int) -> SvgTagNameScan:
    """Scan through a tag name to an XML delimiter, reporting ASCII XML-name validity."""
    var bytes = raw.as_bytes()
    var at = max(0, min(start, len(bytes)))
    if at >= len(bytes) or _tag_stop(bytes[at]):
        return SvgTagNameScan(at, False)
    var valid = _xml_name_start(bytes[at])
    at += 1
    while at < len(bytes) and not _tag_stop(bytes[at]):
        valid = valid and _xml_name_cont(bytes[at])
        at += 1
    return SvgTagNameScan(at, valid)
