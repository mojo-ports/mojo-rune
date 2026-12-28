# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SILK fixed-point arithmetic helpers (two's-complement 16/32/64-bit semantics, RFC 6716 4.2).

All values are `Int32` (Rust `i32`) unless noted; `i16` values are kept as `Int32` and truncated with
`i16t` where Rust performs `as i16`. Rust `/` truncates toward zero, so signed division goes through
`tdiv32`. Rust `wrapping_*` maps to Mojo's wrapping integer operators (`+`, `-`, `*` wrap in Mojo 1.3).

Deviations: Rust slices are replaced by list plus offset arguments at the call sites; shifts take the
Rust `wrapping_shl` path (shift amount masked to 31) only in `shl`.
"""

comptime MAX_FRAMES_PER_PACKET: Int = 3
comptime MAX_NB_SUBFR: Int = 4
comptime MAX_LPC_ORDER: Int = 16
comptime MIN_LPC_ORDER: Int = 10
comptime MAX_FS_KHZ: Int = 16
comptime SUBFRAME_MS: Int = 5
comptime LTP_MEM_MS: Int = 20
comptime MAX_FRAME_LEN: Int = SUBFRAME_MS * MAX_NB_SUBFR * MAX_FS_KHZ
comptime MAX_SUBFRAME_LEN: Int = SUBFRAME_MS * MAX_FS_KHZ
comptime LTP_ORDER: Int = 5
comptime OUTPUT_RATE_KHZ: Int = 48
comptime TYPE_NO_VOICE_ACTIVITY: Int32 = 0
comptime TYPE_VOICED: Int32 = 2
comptime SAMPLE_SCALE_F32: Float32 = 1.0 / 32768.0

# CodingMode (math.rs)
comptime CODING_INDEPENDENT: Int = 0
comptime CODING_INDEPENDENT_NO_LTP_SCALING: Int = 1
comptime CODING_CONDITIONAL: Int = 2

# DecodeKind (math.rs)
comptime KIND_NORMAL: Int = 0
comptime KIND_PACKET_LOST: Int = 1
comptime KIND_LBRR: Int = 2


def zeros32(n: Int) -> List[Int32]:
    var out = List[Int32](capacity=n)
    for _ in range(n):
        out.append(0)
    return out^


def zeros_int(n: Int) -> List[Int]:
    var out = List[Int](capacity=n)
    for _ in range(n):
        out.append(0)
    return out^


def zeros_bool(n: Int) -> List[Bool]:
    var out = List[Bool](capacity=n)
    for _ in range(n):
        out.append(False)
    return out^


def sub32(src: List[Int32], off: Int, n: Int) -> List[Int32]:
    """Copies `src[off:off+n]` into a new list."""
    var out = List[Int32](capacity=n)
    for i in range(n):
        out.append(src[off + i])
    return out^


def put32(mut dst: List[Int32], off: Int, src: List[Int32], n: Int):
    """`dst[off:off+n] = src[0:n]`."""
    for i in range(n):
        dst[off + i] = src[i]


def fill32(mut dst: List[Int32], off: Int, n: Int, v: Int32):
    for i in range(off, off + n):
        dst[i] = v


def move32(mut buf: List[Int32], src: Int, dst: Int, n: Int):
    """Rust `copy_within(src..src+n, dst)` (overlap-safe)."""
    if dst == src or n <= 0:
        return
    if dst < src:
        for i in range(n):
            buf[dst + i] = buf[src + i]
    else:
        var i = n - 1
        while i >= 0:
            buf[dst + i] = buf[src + i]
            i -= 1


def tdiv32(a: Int32, b: Int32) -> Int32:
    """Rust `i32 / i32` (truncates toward zero). `b != 0`."""
    var q = a // b
    if (a % b != 0) and ((a < 0) != (b < 0)):
        q += 1
    return q


def i16t(x: Int32) -> Int32:
    """Rust `x as i16` followed by widening back to i32 (truncation)."""
    return Int32(Int16(x))


def u32_rotr(v: UInt32, r: UInt32) -> UInt32:
    if r == 0:
        return v
    return (v >> r) | (v << (32 - r))


def clz32(x: Int32) -> Int32:
    """Rust `(x as u32).leading_zeros() as i32`."""
    var v = UInt32(x)
    if v == 0:
        return 32
    var n: Int32 = 0
    while (v & 0x8000_0000) == 0:
        n += 1
        v <<= 1
    return n


def clz_frac(x: Int32) -> Tuple[Int32, Int32]:
    var lz = clz32(x)
    var rot = (24 - lz) % 32
    if rot < 0:
        rot += 32
    var frac_q7 = Int32(u32_rotr(UInt32(x), UInt32(rot))) & 0x7F
    return (lz, frac_q7)


def shl(a: Int32, shift: Int32) -> Int32:
    """Rust `a.wrapping_shl(shift as u32)` (shift masked to 31)."""
    return Int32(UInt32(a) << UInt32(shift & 31))


def rshift_round(a: Int32, shift: Int32) -> Int32:
    if shift == 1:
        return (a >> 1) + (a & 1)
    return ((a >> (shift - 1)) + 1) >> 1


def rshift_round64(a: Int64, shift: Int32) -> Int64:
    if shift == 1:
        return (a >> 1) + (a & 1)
    return ((a >> Int64(shift - 1)) + 1) >> 1


def sat16(a: Int32) -> Int32:
    if a > 32767:
        return 32767
    if a < -32768:
        return -32768
    return a


def lshift_sat32(a: Int32, shift_in: Int32) -> Int32:
    var shift = shift_in
    if shift < 0:
        shift = 0
    if shift > 31:
        shift = 31
    var lo = Int32(-2147483648) >> shift
    var hi = Int32(2147483647) >> shift
    var c = a
    if c < lo:
        c = lo
    if c > hi:
        c = hi
    return shl(c, shift)


def smultt(a: Int32, b: Int32) -> Int32:
    return (a >> 16) * (b >> 16)


def smulbb(a: Int32, b: Int32) -> Int32:
    return i16t(a) * i16t(b)


def smlabb(acc: Int32, a: Int32, b: Int32) -> Int32:
    return acc + smulbb(a, b)


def smulwb(a: Int32, b: Int32) -> Int32:
    var b16 = i16t(b)
    var hi = (a >> 16) * b16
    var lo = ((a & 0xFFFF) * b16) >> 16
    return hi + lo


def smlawb(acc: Int32, a: Int32, b: Int32) -> Int32:
    return acc + smulwb(a, b)


def smulww(a: Int32, b: Int32) -> Int32:
    return smulwb(a, b) + a * rshift_round(b, 16)


def smlaww(acc: Int32, a: Int32, b: Int32) -> Int32:
    return smlawb(acc, a, b) + a * rshift_round(b, 16)


def smmul(a: Int32, b: Int32) -> Int32:
    var p = Int64(a) * Int64(b)
    return Int32(p >> 32)


def next_rand(seed: Int32) -> Int32:
    return Int32(907633515) + seed * Int32(196314165)


def wrap_abs32(b: Int32) -> Int32:
    """Rust `i32::wrapping_abs`."""
    if b < 0:
        return -b
    return b


def inverse32_varq(b: Int32, qres: Int32) -> Int32:
    """`round((1 << qres) / b)` with one Newton step."""
    if b == 0:
        return 2147483647
    var b_headrm = clz32(wrap_abs32(b)) - 1
    if b_headrm < 0:
        b_headrm = 0
    var b_nrm = shl(b, b_headrm)
    var denom = b_nrm >> 16
    if denom == 0:
        return 2147483647
    var b_inv = tdiv32(2147483647 >> 2, denom)
    var result = shl(b_inv, 16)
    var err_q32 = shl((1 << 29) - smulwb(b_nrm, b_inv), 3)
    var refined = smlaww(result, err_q32, b_inv)
    var rshift = 61 - b_headrm - qres
    if rshift <= 0:
        return lshift_sat32(refined, -rshift)
    if rshift < 32:
        return refined >> rshift
    return 0


def div32_varq(a: Int32, b: Int32, qres: Int32) -> Int32:
    """`(a << qres) / b` with one Newton step."""
    if a == 0:
        return 0
    if b == 0:
        if a > 0:
            return 2147483647
        return -2147483648
    var a_headrm = clz32(wrap_abs32(a)) - 1
    if a_headrm < 0:
        a_headrm = 0
    var a_nrm = shl(a, a_headrm)
    var b_headrm = clz32(wrap_abs32(b)) - 1
    if b_headrm < 0:
        b_headrm = 0
    var b_nrm = shl(b, b_headrm)
    var denom = b_nrm >> 16
    if denom == 0:
        if a > 0:
            return 2147483647
        return -2147483648
    var b_inv = tdiv32(2147483647 >> 2, denom)
    var result = smulwb(a_nrm, b_inv)
    a_nrm = a_nrm - shl(smmul(b_nrm, result), 3)
    result = smlawb(result, a_nrm, b_inv)
    var rshift = 29 + a_headrm - b_headrm - qres
    if rshift < 0:
        return lshift_sat32(result, -rshift)
    if rshift < 32:
        return result >> rshift
    return 0


def sqrt_approx(x: Int32) -> Int32:
    if x <= 0:
        return 0
    var lz_frac = clz_frac(x)
    var lz = lz_frac[0]
    var frac_q7 = lz_frac[1]
    var base: Int32 = 46214
    if (lz & 1) != 0:
        base = 32768
    var y = base >> (lz >> 1)
    return smlawb(y, y, smulbb(213, frac_q7))


def log2lin(in_log_q7: Int32) -> Int32:
    if in_log_q7 < 0:
        return 0
    var out = shl(1, in_log_q7 >> 7)
    var frac_q7 = in_log_q7 & 0x7F
    var corr = smlawb(frac_q7, smulbb(frac_q7, 128 - frac_q7), -174)
    if in_log_q7 < 2048:
        return out + ((out * corr) >> 7)
    return out + ((out >> 7) * corr)


def sum_sqr_shift(x: List[Int32], off: Int, n: Int) -> Tuple[Int32, Int32]:
    """Energy and right shift of `sum(x[i]^2)` for `x[off:off+n]` (Rust `sum_sqr_shift`)."""
    var nrg: Int32 = 0
    var shift: Int32 = 0
    var pair_end = n - 1
    if pair_end < 0:
        pair_end = 0
    var i = 0
    while i < pair_end:
        var a = x[off + i]
        var b = x[off + i + 1]
        nrg = smlabb(nrg, a, a)
        nrg = smlabb(nrg, b, b)
        i += 2
        if nrg < 0:
            nrg = Int32(UInt32(nrg) >> 2)
            shift = 2
            break
    while i < pair_end:
        var a = x[off + i]
        var b = x[off + i + 1]
        var tmp = smlabb(smulbb(a, a), b, b)
        nrg = nrg + Int32(UInt32(tmp) >> UInt32(shift))
        if nrg < 0:
            nrg = Int32(UInt32(nrg) >> 2)
            shift += 2
        i += 2
    if i == pair_end and n > 0:
        var a = x[off + i]
        var tmp = smulbb(a, a)
        nrg = nrg + Int32(UInt32(tmp) >> UInt32(shift))
    if (UInt32(nrg) & 0xC000_0000) != 0:
        nrg = Int32(UInt32(nrg) >> 2)
        shift += 2
    return (nrg, shift)
