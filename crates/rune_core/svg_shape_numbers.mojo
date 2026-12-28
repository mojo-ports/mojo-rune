# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/validate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Finite, bounded numeric checks for SVG circle and ellipse geometry."""
from std.math import isfinite
from rune_core.svg_limits import SvgLimits
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


@fieldwise_init
struct SvgNumberParse(Copyable, ImplicitlyCopyable):
    var value: Float32
    var valid: Bool
    var finite: Bool


def _trim_coord(raw: String) -> String:
    var bytes = raw.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and (
        bytes[start] == 0x20 or bytes[start] == 0x09 or bytes[start] == 0x0A
        or bytes[start] == 0x0C or bytes[start] == 0x0D
    ):
        start += 1
    while end > start and (
        bytes[end - 1] == 0x20 or bytes[end - 1] == 0x09 or bytes[end - 1] == 0x0A
        or bytes[end - 1] == 0x0C or bytes[end - 1] == 0x0D
    ):
        end -= 1
    if end - start >= 2 and bytes[end - 2] == 112 and bytes[end - 1] == 120:
        end -= 2
    while end > start and (
        bytes[end - 1] == 0x20 or bytes[end - 1] == 0x09 or bytes[end - 1] == 0x0A
        or bytes[end - 1] == 0x0C or bytes[end - 1] == 0x0D
    ):
        end -= 1
    return String(unsafe_from_utf8=bytes[start:end])


def _digit(byte: UInt8) -> Bool:
    return 48 <= byte <= 57


def _parse_number(raw: String) -> SvgNumberParse:
    var bytes = raw.as_bytes()
    var at = 0
    var negative = False
    if at < len(bytes) and (bytes[at] == 43 or bytes[at] == 45):
        negative = bytes[at] == 45
        at += 1
    var value: Float64 = 0.0
    var digits = 0
    while at < len(bytes) and _digit(bytes[at]):
        value = value * 10.0 + Float64(Int(bytes[at]) - 48)
        digits += 1
        at += 1
    var divisor: Float64 = 1.0
    if at < len(bytes) and bytes[at] == 46:
        at += 1
        while at < len(bytes) and _digit(bytes[at]):
            divisor *= 10.0
            value += Float64(Int(bytes[at]) - 48) / divisor
            digits += 1
            at += 1
    if digits == 0:
        return SvgNumberParse(0.0, False, False)
    var exponent = 0
    var exponent_negative = False
    if at < len(bytes) and (bytes[at] == 69 or bytes[at] == 101):
        at += 1
        if at < len(bytes) and (bytes[at] == 43 or bytes[at] == 45):
            exponent_negative = bytes[at] == 45
            at += 1
        var exponent_digits = 0
        while at < len(bytes) and _digit(bytes[at]):
            exponent = min(exponent * 10 + Int(bytes[at]) - 48, 10001)
            exponent_digits += 1
            at += 1
        if exponent_digits == 0:
            return SvgNumberParse(0.0, False, False)
    if at != len(bytes):
        return SvgNumberParse(0.0, False, False)
    if value == 0.0:
        return SvgNumberParse(0.0, True, True)
    if exponent > 400:
        if exponent_negative:
            return SvgNumberParse(0.0, True, True)
        return SvgNumberParse(0.0, True, False)
    for _ in range(exponent):
        if exponent_negative:
            value /= 10.0
        else:
            value *= 10.0
        if not isfinite(value):
            return SvgNumberParse(0.0, True, False)
    if negative:
        value = -value
    var result = Float32(value)
    return SvgNumberParse(result, True, isfinite(result))


def validate_svg_shape_number(
    tag: String, attr: String, raw: String, limits: SvgLimits, nonnegative: Bool
) -> Optional[SvgDiagnostic]:
    """Validate one supported circle/ellipse scalar using upstream px and bound rules."""
    var text = _trim_coord(raw)
    var parsed = _parse_number(text)
    if not parsed.valid:
        var message = String("invalid number \"")
        message += raw
        message += "\" in "
        message += attr
        message += " on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, tag, attr, message)
        )
    if not parsed.finite:
        var message = String("non-finite number \"")
        message += raw
        message += "\" in "
        message += attr
        message += " on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, tag, attr, message)
        )
    if parsed.value < -limits.max_coord or parsed.value > limits.max_coord:
        var message = String(attr)
        message += " coordinate \""
        message += raw
        message += "\" out of bounds on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.LimitExceeded, tag, attr, message)
        )
    if nonnegative and parsed.value < 0.0:
        var message = String("negative ")
        message += attr
        message += " \""
        message += raw
        message += "\" on <"
        message += tag
        message += ">"
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.InvalidValue, tag, attr, message)
        )
    return None
