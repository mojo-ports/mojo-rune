# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fixed-point helpers of the TrueType hinting VM: 26.6 points, 16.16 scale, 2.14 vectors, rounding.

Deviations:
- Rust newtypes `F26Dot6(i32)` and `F2Dot14` become raw `Int32` (26.6) and `Int16` (2.14) values;
  `F26Dot6` operations are plain functions (`f26_*`).
- Rust `wrapping_*` and `Wrapping<T>` arithmetic uses Int64 products and `wrap32` truncation.
  Plain `/` on Int32 truncates toward zero as in Rust; `>>` on Int32 is arithmetic.
"""
from rune_font.be import round_f32_to_i32

comptime ONE_14: Int32 = 0x4000
comptime SQRT2_HALF_14: Int32 = 0x2D41
comptime HEAD_FLAG_FORCE_INTEGER_PPEM: UInt16 = 1 << 3


def wrap32(v: Int64) -> Int32:
    """Keeps the low 32 bits of `v` as a signed value (Rust `as i32`)."""
    return Int32(v)


def wadd(a: Int32, b: Int32) -> Int32:
    return wrap32(Int64(a) + Int64(b))


def wsub(a: Int32, b: Int32) -> Int32:
    return wrap32(Int64(a) - Int64(b))


def wmul(a: Int32, b: Int32) -> Int32:
    return wrap32(Int64(a) * Int64(b))


def wneg(a: Int32) -> Int32:
    return wrap32(-Int64(a))


@fieldwise_init
struct PointI32(Copyable, ImplicitlyCopyable):
    """2D integer vector for unscaled font-unit points and 2.14 unit vectors."""
    var x: Int32
    var y: Int32


@fieldwise_init
struct Point26(Copyable, ImplicitlyCopyable):
    """2D point in 26.6 fixed-point pixel coordinates (raw Int32 components)."""
    var x: Int32
    var y: Int32


def point_i32_unit_x() -> PointI32:
    return PointI32(ONE_14, 0)


def floor_26(x: Int32) -> Int32:
    return x & ~63


def round_26(x: Int32) -> Int32:
    return wadd(x, 32) & ~63


def ceil_26(x: Int32) -> Int32:
    return wadd(x, 63) & ~63


def round_pad(x: Int32, step: Int32) -> Int32:
    return wadd(x, step / 2) & ~(step - 1)


def f26_from_i32(value: Int32) -> Int32:
    """`F26Dot6::from_i32`: `value << 6` (wrapping)."""
    return wrap32(Int64(value) << 6)


def f26_to_i32(v: Int32) -> Int32:
    """`F26Dot6::to_i32`: rounds half toward +inf, then shifts."""
    return wadd(v, 32) >> 6


def f26_from_f32(value: Float32) -> Int32:
    return round_f32_to_i32(value * 64.0)


def f26_to_f32(v: Int32) -> Float32:
    return Float32(v) * (1.0 / 64.0)


def f26_floor(v: Int32) -> Int32:
    return floor_26(v)


def f26_ceil(v: Int32) -> Int32:
    return ceil_26(v)


def f26_round(v: Int32) -> Int32:
    return round_26(v)


def mul_div(a: Int32, b: Int32, c: Int32) -> Int32:
    """`(a * b) / c` rounded to nearest (ties away from zero), as `FT_MulDiv`; 0x7FFF_FFFF if c == 0."""
    var neg = (a < 0) != (b < 0)
    if c < 0:
        neg = not neg
    var au = UInt64(abs(Int64(a)))
    var bu = UInt64(abs(Int64(b)))
    var cu = UInt64(abs(Int64(c)))
    var q: UInt64 = 0x7FFFFFFF
    if cu != 0:
        q = (au * bu + (cu >> 1)) // cu
    var r = wrap32(Int64(q & 0xFFFFFFFF))
    return wneg(r) if neg else r


def mul_div_no_round(a: Int32, b: Int32, c: Int32) -> Int32:
    """`(a * b) / c` truncated toward zero, as `FT_MulDiv_No_Round`; 0x7FFF_FFFF if c == 0."""
    var neg = (a < 0) != (b < 0)
    if c < 0:
        neg = not neg
    var au = UInt64(abs(Int64(a)))
    var bu = UInt64(abs(Int64(b)))
    var cu = UInt64(abs(Int64(c)))
    var q: UInt64 = 0x7FFFFFFF
    if cu != 0:
        q = (au * bu) // cu
    var low = Int64(q & 0xFFFFFFFF)
    var r = wrap32(low)
    return wneg(r) if neg else r


def mul_16dot16(a: Int32, b: Int32) -> Int32:
    """Signed 16.16 multiply with rounding, as `FT_MulFix`."""
    var ab = Int64(a) * Int64(b)
    var bias = Int64(0x8000) + (ab >> 63)
    return wrap32((ab + bias) >> 16)


def div_16dot16(a: Int32, b: Int32) -> Int32:
    """Signed 16.16 divide with rounding, as `FT_DivFix`."""
    var neg = (a < 0) != (b < 0)
    var au = UInt64(abs(Int64(a)))
    var bu = UInt64(abs(Int64(b)))
    var q: UInt64 = 0x7FFFFFFF
    if bu != 0:
        q = ((au << 16) + (bu >> 1)) // bu
    var r = wrap32(Int64(q & 0xFFFFFFFF))
    return wneg(r) if neg else r


def mul_26dot6(a: Int32, b: Int32) -> Int32:
    return mul_div(a, b, 64)


def div_26dot6(a: Int32, b: Int32) -> Int32:
    return mul_div(a, 64, b)


def mul14(a: Int32, b: Int32) -> Int32:
    """Scalar times 2.14 with rounding, as `TT_MulFix14`."""
    var v = Int64(a) * Int64(b)
    v += 0x2000 + (v >> 63)
    return wrap32(v >> 14)


def dot14(ax: Int32, ay: Int32, bx: Int32, by: Int32) -> Int32:
    """2D dot product scaled by 2^-14, as `TT_DotFix14`."""
    var v = Int64(ax) * Int64(bx) + Int64(ay) * Int64(by)
    v += 0x2000 + (v >> 63)
    return wrap32(v >> 14)


def _u32_neg(x: UInt32) -> UInt32:
    return UInt32((Int64(0x100000000) - Int64(x)) & 0xFFFFFFFF)


def _u32_wrap(v: Int64) -> UInt32:
    return UInt32(v & 0xFFFFFFFF)


def normalize14(x: Int32, y: Int32) -> PointI32:
    """Normalizes `(x, y)` to a unit vector in 2.14, as `FT_Vector_NormLen`; (0, 0) for a zero vector."""
    var sx: Int32 = 1
    var sy: Int32 = 1
    var ux = UInt32(Int64(x) & 0xFFFFFFFF)
    var uy = UInt32(Int64(y) & 0xFFFFFFFF)
    if x < 0:
        ux = _u32_neg(ux)
        sx = -sx
    if y < 0:
        uy = _u32_neg(uy)
        sy = -sy
    if ux == 0:
        var ry: Int32 = 0
        if uy > 0:
            ry = wmul(sy, 0x10000) / 4
        return PointI32(x / 4, ry)
    if uy == 0:
        var rx: Int32 = 0
        if ux > 0:
            rx = wmul(sx, 0x10000) / 4
        return PointI32(rx, y / 4)
    var length: UInt32 = (ux + (uy >> 1)) if ux > uy else (uy + (ux >> 1))
    var lz = _leading_zeros32(length)
    var threshold: UInt32 = UInt32(0xAAAAAAAA) >> UInt32(lz) if lz < 32 else 0
    var extra: Int32 = 1 if length >= threshold else 0
    var shift = Int32(lz) - (15 + extra)
    if shift > 0:
        var s = UInt32(shift)
        ux = _u32_wrap(Int64(ux) << Int64(s))
        uy = _u32_wrap(Int64(uy) << Int64(s))
        length = (ux + (uy >> 1)) if ux > uy else (uy + (ux >> 1))
    elif shift < 0:
        var s = UInt32(-shift)
        ux = ux >> s
        uy = uy >> s
        length = length >> s
    var b = wsub(0x10000, Int32(Int64(length) & 0xFFFFFFFF))
    var wx = Int32(Int64(ux) & 0xFFFFFFFF)
    var wy = Int32(Int64(uy) & 0xFFFFFFFF)
    var u = wadd(wx, wmul(wx, b) >> 16)
    var v = wadd(wy, wmul(wy, b) >> 16)
    var iteration = 0
    while True:
        var z = wneg(wadd(wmul(u, u), wmul(v, v))) / 0x200
        z = wmul(z, wadd(0x10000, b) >> 8) / 0x10000
        b = wadd(b, z)
        iteration += 1
        if z <= 0 or iteration >= 16:
            break
        u = wadd(wx, wmul(wx, b) >> 16)
        v = wadd(wy, wmul(wy, b) >> 16)
    return PointI32(wmul(u, sx) / 4, wmul(v, sy) / 4)


def _leading_zeros32(v: UInt32) -> Int:
    if v == 0:
        return 32
    var n = 0
    var x = v
    while (x & 0x80000000) == 0:
        x = x << 1
        n += 1
    return n


comptime ROUND_GRID = 0
comptime ROUND_HALF_GRID = 1
comptime ROUND_DOUBLE_GRID = 2
comptime ROUND_DOWN_TO_GRID = 3
comptime ROUND_UP_TO_GRID = 4
comptime ROUND_OFF = 5
comptime ROUND_SUPER = 6
comptime ROUND_SUPER45 = 7


@fieldwise_init
struct RoundState(Copyable, ImplicitlyCopyable):
    """TrueType graphics-state rounding configuration.

    Deviation: `RoundMode` (no payload) is an Int code `ROUND_*` (Rust enum with 8 unit variants).
    """
    var mode: Int
    var threshold: Int32
    var phase: Int32
    var period: Int32

    @staticmethod
    def default_state() -> RoundState:
        return RoundState(ROUND_GRID, 0, 0, 64)

    def set_super(mut self, selector: Int32, is_45: Bool):
        var grid_period = SQRT2_HALF_14 if is_45 else ONE_14
        var sel_hi = selector & 0xC0
        var period: Int32 = grid_period
        if sel_hi == 0x00:
            period = grid_period / 2
        elif sel_hi == 0x80:
            period = wmul(grid_period, 2)
        var sel_ph = selector & 0x30
        var phase: Int32 = period / 4 if sel_ph == 0x10 else (period / 2 if sel_ph == 0x20 else 0)
        if sel_ph == 0x30:
            phase = wmul(period, 3) / 4
        var low = selector & 0x0F
        var threshold: Int32 = period - 1 if low == 0 else wmul(low - 4, period) / 8
        self.period = period >> 8
        self.phase = phase >> 8
        self.threshold = threshold >> 8
        self.mode = ROUND_SUPER45 if is_45 else ROUND_SUPER

    def round(self, distance: Int32) -> Int32:
        """Rounds `distance` (26.6) per the active mode, keeping sign symmetry as FreeType/skrifa."""
        var d = distance
        if self.mode == ROUND_GRID:
            if d >= 0:
                return _clamp_non_neg(round_26(d))
            return _clamp_non_pos(wneg(round_26(wneg(d))))
        if self.mode == ROUND_HALF_GRID:
            if d >= 0:
                return _clamp_non_neg(wadd(floor_26(d), 32))
            return _clamp_non_pos(wneg(wadd(floor_26(wneg(d)), 32)))
        if self.mode == ROUND_DOUBLE_GRID:
            if d >= 0:
                return _clamp_non_neg(round_pad(d, 32))
            return _clamp_non_pos(wneg(round_pad(wneg(d), 32)))
        if self.mode == ROUND_DOWN_TO_GRID:
            if d >= 0:
                return _clamp_non_neg(floor_26(d))
            return _clamp_non_pos(wneg(floor_26(wneg(d))))
        if self.mode == ROUND_UP_TO_GRID:
            if d >= 0:
                return _clamp_non_neg(ceil_26(d))
            return _clamp_non_pos(wneg(ceil_26(wneg(d))))
        if self.mode == ROUND_OFF:
            return d
        if self.mode == ROUND_SUPER:
            var adj = wsub(self.threshold, self.phase)
            var mask = wneg(self.period)
            if d >= 0:
                var v = wadd(wadd(d, adj) & mask, self.phase)
                return self.phase if v < 0 else v
            var v2 = wsub(wneg(wsub(adj, d) & mask), self.phase)
            return wneg(self.phase) if v2 > 0 else v2
        # ROUND_SUPER45
        if self.period <= 0:
            return d
        var adj45 = wsub(self.threshold, self.phase)
        if d >= 0:
            var v3 = wadd(wmul(wadd(d, adj45) / self.period, self.period), self.phase)
            return self.phase if v3 < 0 else v3
        var v4 = wsub(wneg(wmul(wsub(adj45, d) / self.period, self.period)), self.phase)
        return wneg(self.phase) if v4 > 0 else v4


def _clamp_non_neg(v: Int32) -> Int32:
    return 0 if v < 0 else v


def _clamp_non_pos(v: Int32) -> Int32:
    return 0 if v > 0 else v


def compute_hinted_scale(ppem: Float32, units_per_em: UInt16, head_flags: UInt16) -> Optional[Int32]:
    """16.16 scale from unscaled font units to 26.6 pixels; None when out of range.

    Deviation: Rust `Option<i32>` is `Optional[Int32]`.
    """
    if ppem != ppem or ppem <= 0.0 or ppem >= 33554432.0 or units_per_em == 0:
        return None
    var eff_ppem = ppem
    if (head_flags & HEAD_FLAG_FORCE_INTEGER_PPEM) != 0:
        eff_ppem = f26_to_f32(round_26(f26_from_f32(ppem)))
    var num = Int64(eff_ppem * 64.0)
    var den = Int64(units_per_em)
    var q = ((num << 16) + (den >> 1)) // den
    if q > 2147483647 or q < -2147483648:
        return None
    return Optional[Int32](Int32(q))


def compute_rounded_ppem(scale: Int32, units_per_em: UInt16) -> Int32:
    return wadd(mul_16dot16(scale, Int32(units_per_em)), 32) >> 6


def scale_funit(value: Int32, scale: Int32) -> Int32:
    return mul_16dot16(value, scale)
