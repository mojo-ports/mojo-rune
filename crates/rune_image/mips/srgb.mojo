# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/srgb.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""sRGB transfer lookup tables shared by mip building and area resampling.

Deviation: the Rust `LazyLock<Srgb>` static is built once in `srgb_table()` and returned by value
(the tables are small; callers hold the result for the duration of a loop).
"""

from std.ffi import external_call
from std.math import floor, inf
from rune_motion.math import round_away

comptime STEPS: Int = 4096


def _powf(x: Float32, y: Float32) -> Float32:
    """libm `powf`, the same call Rust's `f32::powf` makes, so table entries match bit for bit."""
    return external_call["powf", Float32](x, y)


def srgb_decode(c: Float32) -> Float32:
    """Rune `srgb_decode` (rune-motion value.rs) with libm powf."""
    if c <= Float32(0.04045):
        return c / Float32(12.92)
    return _powf((c + Float32(0.055)) / Float32(1.055), Float32(2.4))


def srgb_encode(c: Float32) -> Float32:
    """Rune `srgb_encode` (rune-motion value.rs) with libm powf."""
    if c <= Float32(0.0031308):
        return c * Float32(12.92)
    return Float32(1.055) * _powf(c, Float32(1.0) / Float32(2.4)) - Float32(0.055)


def byte_of(v: Float32) -> UInt8:
    """Rust `byte(v)`: `(v.clamp(0, 1) * 255).round() as u8`."""
    var c = v
    if c < Float32(0.0):
        c = Float32(0.0)
    if c > Float32(1.0):
        c = Float32(1.0)
    return UInt8(Int(round_away(c * Float32(255.0))))


@fieldwise_init
struct Srgb(Copyable, Movable):
    var decode: List[Float32]
    var up: List[Float32]
    var coarse: List[UInt8]
    var decode_u16: List[UInt16]
    var up_u16: List[UInt16]
    var coarse_u16: List[UInt8]

    def encode(self, v: Float32, a: UInt8) -> UInt8:
        return self.encode_clamped(v, Float32(Int(a)) * (Float32(1.0) / Float32(255.0)))

    def encode_opaque(self, v: Float32) -> UInt8:
        return self.encode_clamped(v, Float32(1.0))

    def encode_clamped(self, v0: Float32, max_v: Float32) -> UInt8:
        var v = v0
        if v < Float32(0.0):
            v = Float32(0.0)
        if v > max_v:
            v = max_v
        var idx = Int(v * Float32(STEPS))
        var b = self.coarse[idx]
        var bump: UInt8 = 1 if v >= self.up[Int(b)] else 0
        return b + bump

    def encode_linear_clamped(self, v: Float32) -> UInt8:
        if v > Float32(0.0):
            if v >= Float32(1.0):
                return 255
            var b = self.coarse[Int(v * Float32(STEPS))]
            var bump: UInt8 = 1 if v >= self.up[Int(b)] else 0
            return b + bump
        return 0

    def encode_u16_opaque(self, v: UInt16) -> UInt8:
        var b = self.coarse_u16[Int(v >> 4)]
        var bump: UInt8 = 1 if v >= self.up_u16[Int(b)] else 0
        return b + bump

    def encode_u16(self, v: UInt16, a: UInt8) -> UInt8:
        var lim = UInt16(Int(a) * 257)
        var m = v if v < lim else lim
        return self.encode_u16_opaque(m)


def srgb_table() -> Srgb:
    var decode = List[Float32]()
    for i in range(256):
        decode.append(srgb_decode(Float32(i) / Float32(255.0)))
    var up = List[Float32]()
    for k in range(256):
        up.append(srgb_decode((Float32(k) + Float32(0.5)) / Float32(255.0)))
    up[255] = inf[DType.float32]()
    var decode_u16 = List[UInt16]()
    for i in range(256):
        decode_u16.append(UInt16(Int(round_away(decode[i] * Float32(65535.0)))))
    var up_u16 = List[UInt16]()
    for _ in range(256):
        up_u16.append(UInt16(65535))
    for k in range(255):
        var tf = floor(up[k] * Float32(65535.0))
        if tf < Float32(0.0):
            tf = Float32(0.0)
        if tf > Float32(65535.0):
            tf = Float32(65535.0)
        var t = Int(tf)
        while t < 65535 and Int(byte_of(srgb_encode(Float32(t) / Float32(65535.0)))) <= k:
            t += 1
        up_u16[k] = UInt16(t)
    var coarse_u16 = List[UInt8]()
    for bin in range(STEPS):
        var low = bin << 4
        var cnt = 0
        for t in range(256):
            if Int(up_u16[t]) <= low:
                cnt += 1
        var val = cnt if cnt < 254 else 254
        coarse_u16.append(UInt8(val))
    var coarse = List[UInt8]()
    for i in range(STEPS + 1):
        var x = Float32(i) / Float32(STEPS)
        var cnt = 0
        for t in range(256):
            if up[t] <= x:
                cnt += 1
        coarse.append(UInt8(cnt))
    return Srgb(decode^, up^, coarse^, decode_u16^, up_u16^, coarse_u16^)
