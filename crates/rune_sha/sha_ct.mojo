# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-sha/src/ct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Constant-time byte-slice comparison, memory wiping, and lowercase hex encoding."""

comptime HEX_LOWER = "0123456789abcdef"


def constant_time_eq(a: Span[mut=False, UInt8, _], b: Span[mut=False, UInt8, _]) -> Bool:
    """Equality that accumulates every differing byte (no early exit).

    Mojo has no black_box; the accumulator is the only guard (best effort)."""
    var diff = len(a) ^ len(b)
    var n = min(len(a), len(b))
    for i in range(n):
        diff |= Int(a[i] ^ b[i])
    return diff == 0


def hex_lower(bytes: Span[mut=False, UInt8, _]) -> String:
    var out = List[UInt8](capacity=len(bytes) * 2)
    var hex = HEX_LOWER.as_bytes()
    for i in range(len(bytes)):
        var b = bytes[i]
        out.append(hex[Int(b >> 4)])
        out.append(hex[Int(b & 0x0F)])
    return String(unsafe_from_utf8=out)


def hex_lower_into(bytes: Span[mut=False, UInt8, _], mut out: List[UInt8]) raises -> String:
    """Writes hex digits into the prefix of `out`; raises when `out` is too small
    (Rust panics with the same message)."""
    var needed = len(bytes) * 2
    if len(out) < needed:
        raise Error(String("hex output buffer too small: need ", needed, " bytes, got ", len(out)))
    var hex = HEX_LOWER.as_bytes()
    for i in range(len(bytes)):
        out[i * 2] = hex[Int(bytes[i] >> 4)]
        out[i * 2 + 1] = hex[Int(bytes[i] & 0x0F)]
    return String(unsafe_from_utf8=Span(out)[:needed])


def hex_lower_32(digest: Span[mut=False, UInt8, _]) -> String:
    return hex_lower(digest)


def hex_lower_64(digest: Span[mut=False, UInt8, _]) -> String:
    return hex_lower(digest)


def wipe_bytes(mut buf: List[UInt8]):
    for i in range(len(buf)):
        buf[i] = 0
