# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/raster.rs (types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`StillRaster` and shared still-decode helpers (split out of `raster.rs` so the per-codec
adapters can import it without a cycle back into the dispatcher)."""

from rune_image.lib import ColorGamut


@fieldwise_init
struct StillRaster(Copyable, Movable):
    var width: Int
    var height: Int
    var rgba: List[UInt8]
    var gamut: ColorGamut
    var has_intrinsic: Bool
    var intrinsic_w: Float32
    var intrinsic_h: Float32


def over_budget() -> Error:
    return Error("ImageError(\"image exceeds pixel budget\")")


def has_prefix(bytes: List[UInt8], p: List[UInt8]) -> Bool:
    if len(bytes) < len(p):
        return False
    for i in range(len(p)):
        if bytes[i] != p[i]:
            return False
    return True


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^
