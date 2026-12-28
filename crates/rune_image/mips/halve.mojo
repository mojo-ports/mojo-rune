# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/halve.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear-light halving of one mip level into the next, a slice of rows at a time (part 72.5).

`downsample_mip_rows` mirrors the Rust `downsample_mip_rows`: rows `row_start..row_end` of the
output are appended to `out`. Even sides use the `u16` 2x2 box paths; odd sides use the exact
separable polyphase weights (1 tap for side 1, 2 equal taps for even sides, `[nn - i, nn, i + 1]`
over `2*nn + 1` for odd sides >= 3).

Deviations: the Rust generic `const STRAIGHT`/`const X_TAPS` parameters are runtime `Bool`/`Int`
arguments (same arithmetic, same float order). Rust `Vec<u8>` output is a `mut List[UInt8]`. Rust
`u32` integer math is done in `Int` (64-bit), which holds every intermediate value here.
"""

from rune_image.mips.srgb import Srgb


comptime INV_255: Float32 = Float32(1.0) / Float32(255.0)


def _axis_den(n: Int) -> Int:
    """Rust `axis_den`: 1 for side 1, 2 for even sides, `n` for odd sides."""
    if n == 1:
        return 1
    if n % 2 == 0:
        return 2
    return n


def _px(src: List[UInt8], p: Int, c: Int) -> Int:
    """Channel `c` of pixel `p` (RGBA8, so the byte index is `4 * p + c`)."""
    return Int(src[4 * p + c])


def _dec16(srgb: Srgb, src: List[UInt8], p: Int, c: Int) -> Int:
    return Int(srgb.decode_u16[_px(src, p, c)])


def _rows_2x2_straight(
    w: Int, src: List[UInt8], row_start: Int, row_end: Int, mut out: List[UInt8], srgb: Srgb
):
    """Rust `downsample_rows_2x2_straight_u16`: premultiply each pixel once, then average."""
    var nw = w // 2
    for y in range(row_start, row_end):
        for x in range(nw):
            var i0 = 2 * y * w + 2 * x
            var i1 = i0 + 1
            var i2 = i0 + w
            var i3 = i2 + 1
            var a0 = _px(src, i0, 3)
            var a1 = _px(src, i1, 3)
            var a2 = _px(src, i2, 3)
            var a3 = _px(src, i3, 3)
            if a0 == 255 and a1 == 255 and a2 == 255 and a3 == 255:
                for c in range(3):
                    var s = (
                        _dec16(srgb, src, i0, c)
                        + _dec16(srgb, src, i1, c)
                        + _dec16(srgb, src, i2, c)
                        + _dec16(srgb, src, i3, c)
                        + 2
                    )
                    out.append(srgb.encode_u16_opaque(UInt16(s >> 2)))
                out.append(UInt8(255))
            else:
                var a = (a0 + a1 + a2 + a3 + 2) >> 2
                if a == 0:
                    out.append(UInt8(0))
                    out.append(UInt8(0))
                    out.append(UInt8(0))
                    out.append(UInt8(0))
                else:
                    for c in range(3):
                        var s = (
                            _dec16(srgb, src, i0, c) * a0
                            + _dec16(srgb, src, i1, c) * a1
                            + _dec16(srgb, src, i2, c) * a2
                            + _dec16(srgb, src, i3, c) * a3
                            + 510
                        )
                        out.append(srgb.encode_u16(UInt16(s // 1020), UInt8(a)))
                    out.append(UInt8(a))


def _rows_2x2_premul(
    w: Int, src: List[UInt8], row_start: Int, row_end: Int, mut out: List[UInt8], srgb: Srgb
):
    """Rust `downsample_rows_2x2_premul_u16`: input is already premultiplied sRGB RGBA8."""
    var nw = w // 2
    for y in range(row_start, row_end):
        for x in range(nw):
            var i0 = 2 * y * w + 2 * x
            var i1 = i0 + 1
            var i2 = i0 + w
            var i3 = i2 + 1
            var sum_a = _px(src, i0, 3) + _px(src, i1, 3) + _px(src, i2, 3) + _px(src, i3, 3)
            var a = (sum_a + 2) >> 2
            if a == 0:
                out.append(UInt8(0))
                out.append(UInt8(0))
                out.append(UInt8(0))
                out.append(UInt8(0))
            else:
                for c in range(3):
                    var s = (
                        _dec16(srgb, src, i0, c)
                        + _dec16(srgb, src, i1, c)
                        + _dec16(srgb, src, i2, c)
                        + _dec16(srgb, src, i3, c)
                        + 2
                    )
                    out.append(srgb.encode_u16(UInt16(s >> 2), UInt8(a)))
                out.append(UInt8(a))


def _accum_px(
    src: List[UInt8], p: Int, w: Int, straight: Bool, dec: List[Float32]
) -> Tuple[Float32, Float32, Float32, Int]:
    """Rust `accum_px`: one tap of weight `w`; returns the colour sums and the weighted alpha."""
    var a = _px(src, p, 3)
    var fw = Float32(w)
    if straight:
        if a == 0:
            return (Float32(0.0), Float32(0.0), Float32(0.0), 0)
        var weight = fw
        if a != 255:
            weight = fw * (Float32(a) * INV_255)
        return (
            dec[_px(src, p, 0)] * weight,
            dec[_px(src, p, 1)] * weight,
            dec[_px(src, p, 2)] * weight,
            a * w,
        )
    if _px(src, p, 0) == 0 and _px(src, p, 1) == 0 and _px(src, p, 2) == 0 and a == 0:
        return (Float32(0.0), Float32(0.0), Float32(0.0), 0)
    return (
        dec[_px(src, p, 0)] * fw,
        dec[_px(src, p, 1)] * fw,
        dec[_px(src, p, 2)] * fw,
        a * w,
    )


def _sample_x(
    src: List[UInt8],
    row_base: Int,
    x: Int,
    nw: Int,
    dec: List[Float32],
    straight: Bool,
    x_taps: Int,
) -> Tuple[Float32, Float32, Float32, Int, Bool]:
    """Rust `sample_x`: horizontal taps for output column `x` of one source row.

    Returns `(r, g, b, sum_a, opaque)`; `opaque` is true when every tap was alpha 255.
    """
    if x_taps == 1:
        var p0 = row_base
        if _px(src, p0, 3) == 255:
            return (dec[_px(src, p0, 0)], dec[_px(src, p0, 1)], dec[_px(src, p0, 2)], 255, True)
        var t0 = _accum_px(src, p0, 1, straight, dec)
        return (t0[0], t0[1], t0[2], t0[3], False)
    if x_taps == 2:
        var p0 = row_base + 2 * x
        var p1 = p0 + 1
        if (_px(src, p0, 3) & _px(src, p1, 3)) == 255:
            return (
                dec[_px(src, p0, 0)] + dec[_px(src, p1, 0)],
                dec[_px(src, p0, 1)] + dec[_px(src, p1, 1)],
                dec[_px(src, p0, 2)] + dec[_px(src, p1, 2)],
                510,
                True,
            )
        var t0 = _accum_px(src, p0, 1, straight, dec)
        var t1 = _accum_px(src, p1, 1, straight, dec)
        return (
            t0[0] + t1[0],
            t0[1] + t1[1],
            t0[2] + t1[2],
            t0[3] + t1[3],
            False,
        )
    # Three taps: weights `[nw - x, nw, x + 1]` over `2 * nw + 1`.
    var p0 = row_base + 2 * x
    var p1 = p0 + 1
    var p2 = p0 + 2
    var wx0 = nw - x
    var wx1 = nw
    var wx2 = x + 1
    if (_px(src, p0, 3) & _px(src, p1, 3) & _px(src, p2, 3)) == 255:
        var f0 = Float32(wx0)
        var f1 = Float32(wx1)
        var f2 = Float32(wx2)
        return (
            dec[_px(src, p0, 0)] * f0 + dec[_px(src, p1, 0)] * f1 + dec[_px(src, p2, 0)] * f2,
            dec[_px(src, p0, 1)] * f0 + dec[_px(src, p1, 1)] * f1 + dec[_px(src, p2, 1)] * f2,
            dec[_px(src, p0, 2)] * f0 + dec[_px(src, p1, 2)] * f1 + dec[_px(src, p2, 2)] * f2,
            255 * (2 * nw + 1),
            True,
        )
    var t0 = _accum_px(src, p0, wx0, straight, dec)
    var t1 = _accum_px(src, p1, wx1, straight, dec)
    var t2 = _accum_px(src, p2, wx2, straight, dec)
    return (
        t0[0] + t1[0] + t2[0],
        t0[1] + t1[1] + t2[1],
        t0[2] + t1[2] + t2[2],
        t0[3] + t1[3] + t2[3],
        False,
    )


def _emit_odd_row(
    src: List[UInt8],
    layer_bases: List[Int],
    wy_f: List[Float32],
    wy_u: List[Int],
    nw: Int,
    denom: Int,
    straight: Bool,
    x_taps: Int,
    srgb: Srgb,
    mut out: List[UInt8],
):
    """Rust `emit_odd_row`: one output row from `len(layer_bases)` source rows."""
    var half_denom = denom // 2
    for x in range(nw):
        var s0 = Float32(0.0)
        var s1 = Float32(0.0)
        var s2 = Float32(0.0)
        var sum_a = 0
        var opaque = True
        for l in range(len(layer_bases)):
            var rs = _sample_x(src, layer_bases[l], x, nw, srgb.decode, straight, x_taps)
            opaque = opaque and rs[4]
            s0 += rs[0] * wy_f[l]
            s1 += rs[1] * wy_f[l]
            s2 += rs[2] * wy_f[l]
            sum_a += rs[3] * wy_u[l]
        if opaque:
            out.append(srgb.encode_opaque(s0))
            out.append(srgb.encode_opaque(s1))
            out.append(srgb.encode_opaque(s2))
            out.append(UInt8(255))
            continue
        # Exact round-half-away-from-zero in integer space (see the Rust comment in halve.rs).
        var a = min((sum_a + half_denom) // denom, 255)
        if a == 0:
            out.append(UInt8(0))
            out.append(UInt8(0))
            out.append(UInt8(0))
            out.append(UInt8(0))
        else:
            out.append(srgb.encode(s0, UInt8(a)))
            out.append(srgb.encode(s1, UInt8(a)))
            out.append(srgb.encode(s2, UInt8(a)))
            out.append(UInt8(a))


def _rows_odd(
    w: Int,
    h: Int,
    src: List[UInt8],
    straight: Bool,
    row_start: Int,
    row_end: Int,
    mut out: List[UInt8],
    srgb: Srgb,
):
    """Rust `downsample_rows_odd`: exact separable polyphase halving for any non-even size."""
    if w == 0 or h == 0 or row_start >= row_end:
        return
    var nw = max(w // 2, 1)
    var nh = max(h // 2, 1)
    var denom = _axis_den(w) * _axis_den(h)
    var inv_area = Float32(Float64(1.0) / Float64(denom))
    var x_taps = 3
    if w == 1:
        x_taps = 1
    elif w % 2 == 0:
        x_taps = 2
    for y in range(row_start, row_end):
        var bases = List[Int]()
        var wy_f = List[Float32]()
        var wy_u = List[Int]()
        if h == 1:
            bases.append(0)
            wy_f.append(inv_area)
            wy_u.append(1)
        elif h % 2 == 0:
            bases.append(2 * y * w)
            bases.append((2 * y + 1) * w)
            wy_f.append(inv_area)
            wy_f.append(inv_area)
            wy_u.append(1)
            wy_u.append(1)
        else:
            var wy0 = nh - y
            var wy1 = nh
            var wy2 = y + 1
            bases.append(2 * y * w)
            bases.append((2 * y + 1) * w)
            bases.append((2 * y + 2) * w)
            wy_f.append(Float32(wy0) * inv_area)
            wy_f.append(Float32(wy1) * inv_area)
            wy_f.append(Float32(wy2) * inv_area)
            wy_u.append(wy0)
            wy_u.append(wy1)
            wy_u.append(wy2)
        _emit_odd_row(src, bases, wy_f, wy_u, nw, denom, straight, x_taps, srgb, out)


def downsample_mip_rows(
    w: Int,
    h: Int,
    src: List[UInt8],
    straight: Bool,
    row_start: Int,
    row_end: Int,
    mut out: List[UInt8],
    srgb: Srgb,
):
    """Halve rows `row_start..row_end` of the `w` x `h` RGBA8 `src` and append them to `out`.

    `straight` selects straight-alpha input (premultiplied in linear light) or premultiplied input.
    Empty row ranges and zero dimensions append nothing.
    """
    if w == 0 or h == 0 or row_start >= row_end:
        return
    if w % 2 == 0 and h % 2 == 0:
        if straight:
            _rows_2x2_straight(w, src, row_start, row_end, out, srgb)
        else:
            _rows_2x2_premul(w, src, row_start, row_end, out, srgb)
    else:
        _rows_odd(w, h, src, straight, row_start, row_end, out, srgb)
