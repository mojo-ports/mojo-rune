# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Foundation text primitives shared across layout and editing crates without a shaping engine.

Deviations: `encode_wide_nul` returns a `List[UInt16]` built from the code points of the String
(Mojo 1.3 has no UTF-16 view on String). The `_into` variant clears and refills a caller's list,
keeping its allocation.
"""


enum Affinity(Copyable, ImplicitlyCopyable, Equatable):
    """Determines how a caret attaches to a cluster at a soft-wrap or bidi boundary."""

    case Downstream
    case Upstream

    def value(self) -> UInt8:
        """The upstream discriminant: Downstream = 0, Upstream = 1 (`#[repr(u8)]`)."""
        match self:
            case Affinity.Downstream:
                return 0
            case Affinity.Upstream:
                return 1

    def invert(self) -> Affinity:
        """Returns the opposite caret affinity (Downstream <-> Upstream)."""
        match self:
            case Affinity.Downstream:
                return Affinity.Upstream
            case Affinity.Upstream:
                return Affinity.Downstream


def default_affinity() -> Affinity:
    """`Affinity::default()`: Downstream."""
    return Affinity.Downstream


def _push_utf16(s: String, mut out: List[UInt16]):
    for cp in s.codepoints():
        var c = UInt32(cp.to_u32())
        if c < 0x10000:
            out.append(UInt16(c))
        else:
            var v = c - 0x10000
            out.append(UInt16(0xD800 + (v >> 10)))
            out.append(UInt16(0xDC00 + (v & 0x3FF)))


def encode_wide_nul(s: String) -> List[UInt16]:
    """`s` as a NUL-terminated UTF-16 buffer."""
    var wide = List[UInt16](capacity=len(s.as_bytes()) + 1)
    _push_utf16(s, wide)
    wide.append(0)
    return wide^


def encode_wide_nul_into(mut buf: List[UInt16], parts: List[String]):
    """Clears `buf`, encodes every string in `parts` as UTF-16 and appends a trailing NUL,
    reusing `buf`'s allocation."""
    buf.clear()
    var bound = 1
    for p in parts:
        bound += len(p.as_bytes())
    buf.reserve(bound)
    for p in parts:
        _push_utf16(p, buf)
    buf.append(0)
