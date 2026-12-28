# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/codebook.rs,
# crates/rune-audio/src/vorbis/floor.rs, crates/rune-audio/src/vorbis/mdct.rs and
# crates/rune-audio/src/vorbis/residue.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis shared types (part 153.22): the types and free functions that the Vorbis codebook, floor,
MDCT and residue modules use across their import cycle, ported before those modules.

Contents: `HuffTree` and `Codebook` (codebook.rs), `MAX_FLOOR1_VALUES` and `Floor1` (floor.rs),
`Imdct`, `build_window_slope`, `apply_window`, `overlap_add_and_save` (mdct.rs), `Residue`,
`ResidueScratch` and `inverse_couple` (residue.rs).

Deviations from upstream (same as the owning modules):
- Structs are flattened as in `vorbis/codebook.mojo`, `vorbis/floor.mojo` and `vorbis/residue.mojo`
  (`Floor1Class` is flattened into parallel lists; `Residue.books` holds `classification * 8 + stage`).
- `ResidueKind` is the Int constants `RESIDUE_FORMAT0..2`; `VqLookup` is flattened into `vq_*` fields.
- Parsers and decoders (`Codebook::parse`, `Floor1::parse`, `Residue::parse`, `decode`) are not here:
  they stay in their own parts (153.24, 153.25) because they need code from those parts.

The owning modules still define their own copies until their parts import from here.
"""

from rune_audio.vorbis.bits import is_finite_f32

comptime MAX_FLOOR1_VALUES: Int = 65
comptime VQ_NONE: Int = 0
comptime VQ_DENSE: Int = 1
comptime VQ_IMPLICIT: Int = 2
comptime VQ_EXPLICIT: Int = 3
comptime RESIDUE_FORMAT0: Int = 0
comptime RESIDUE_FORMAT1: Int = 1
comptime RESIDUE_FORMAT2: Int = 2


@fieldwise_init
struct HuffTree(Copyable):
    """Flattened trie: `nodes[2*i + b]` is 0 (empty), a positive node index, or `!symbol` (< 0)."""

    var nodes: List[Int]
    var has_tree: Bool


@fieldwise_init
struct Codebook(Copyable):
    var dimensions: Int
    var entries: Int
    var tree: HuffTree
    var vq_kind: Int
    var vq_sequence_p: Bool
    var vq_values: List[Float32]

    def has_vq(self) -> Bool:
        return self.vq_kind != VQ_NONE


@fieldwise_init
struct Floor1(Copyable):
    var partitions: Int
    var partition_class_list: List[Int]
    var class_dims: List[Int]
    var class_subclasses: List[Int]
    var class_masterbook: List[Int]
    var class_books: List[Int]
    var multiplier: Int
    var values: Int
    var x_list: List[Int]
    var sorted_order: List[Int]
    var low_neighbor: List[Int]
    var high_neighbor: List[Int]


@fieldwise_init
struct Residue(Copyable):
    var kind: Int
    var begin: Int
    var end: Int
    var partition_size: Int
    var classifications: Int
    var classbook: Int
    var pass_mask: Int
    var books: List[Int]


@fieldwise_init
struct ResidueScratch(Copyable):
    """Reusable scratch buffers for residue decoding (`ResidueScratch` in residue.rs)."""

    var classifications: List[Int]
    var interleaved: List[Float32]


def residue_scratch_new() -> ResidueScratch:
    return ResidueScratch(List[Int](), List[Float32]())


comptime FRAC_PI_2: Float64 = 1.5707963267948966
comptime TAU: Float64 = 6.283185307179586


def sin_cos_f64(x: Float64) -> Tuple[Float64, Float64]:
    var scaled = x / FRAC_PI_2
    var quadrant: Int
    if scaled >= 0.0:
        quadrant = Int(scaled + 0.5)
    else:
        quadrant = Int(scaled - 0.5)
    var r = x - Float64(quadrant) * FRAC_PI_2
    var r2 = r * r
    var s = r * (
        1.0
        + r2
        * (
            -1.0 / 6.0
            + r2
            * (
                1.0 / 120.0
                + r2
                * (
                    -1.0 / 5040.0
                    + r2
                    * (
                        1.0 / 362880.0
                        + r2
                        * (
                            -1.0 / 39916800.0
                            + r2 * (1.0 / 6227020800.0 - r2 / 1307674368000.0)
                        )
                    )
                )
            )
        )
    )
    var c = 1.0 + r2 * (
        -0.5
        + r2
        * (
            1.0 / 24.0
            + r2
            * (
                -1.0 / 720.0
                + r2
                * (
                    1.0 / 40320.0
                    + r2
                    * (
                        -1.0 / 3628800.0
                        + r2 * (1.0 / 479001600.0 + r2 * (-1.0 / 87178291200.0 + r2 / 20922789888000.0))
                    )
                )
            )
        )
    )
    var q = quadrant % 4
    if q < 0:
        q += 4
    if q == 0:
        return (s, c)
    if q == 1:
        return (c, -s)
    if q == 2:
        return (-s, -c)
    return (-c, s)


def window_slope_sample(i: Int, n: Int) -> Float32:
    var inner = (Float64(i) + 0.5) / Float64(n) * FRAC_PI_2
    var sc = sin_cos_f64(inner)
    var s = sc[0]
    var w = sin_cos_f64(FRAC_PI_2 * s * s)[0]
    return Float32(w)


def build_window_slope(n: Int) -> List[Float32]:
    var win = List[Float32]()
    for i in range(n):
        win.append(window_slope_sample(i, n))
    return win^


@fieldwise_init
struct Imdct(Copyable):
    var n: Int
    var tw_re: List[Float64]
    var tw_im: List[Float64]
    var fft_re: List[Float64]
    var fft_im: List[Float64]
    var bitrev: List[Int]
    var buf_re: List[Float64]
    var buf_im: List[Float64]


def imdct_new(n: Int) raises -> Imdct:
    if n < 64 or n > 8192 or (n & (n - 1)) != 0:
        raise Error("InvalidHeader")
    var n4 = n // 4
    var log_n4 = 0
    var tmp = n4
    while tmp > 1:
        log_n4 += 1
        tmp >>= 1
    var tw_re = List[Float64]()
    var tw_im = List[Float64]()
    var scale = TAU / Float64(n)
    for k in range(n4):
        var sc = sin_cos_f64(scale * (Float64(k) + 0.125))
        tw_re.append(sc[1])
        tw_im.append(sc[0])
    var half_n4 = n4 // 2
    var fft_re = List[Float64]()
    var fft_im = List[Float64]()
    var fft_scale = TAU / Float64(n4)
    for k in range(half_n4):
        var sc2 = sin_cos_f64(fft_scale * Float64(k))
        fft_re.append(sc2[1])
        fft_im.append(-sc2[0])
    var bitrev = List[Int]()
    for i in range(n4):
        var rev = 0
        var v = i
        for _ in range(log_n4):
            rev = (rev << 1) | (v & 1)
            v >>= 1
        bitrev.append(rev)
    var buf_re = List[Float64]()
    var buf_im = List[Float64]()
    for _ in range(n4):
        buf_re.append(0.0)
        buf_im.append(0.0)
    return Imdct(n, tw_re^, tw_im^, fft_re^, fft_im^, bitrev^, buf_re^, buf_im^)


def imdct_transform(
    mut imd: Imdct,
    spectrum: List[Float32],
    s_off: Int,
    mut out: List[Float32],
    o_off: Int,
):
    """Inverse MDCT of `spectrum[s_off : s_off + n/2]` into `out[o_off : o_off + n]`."""
    var n = imd.n
    var n2 = n // 2
    var n4 = n // 4
    var n8 = n // 8
    var n34 = n - n4
    for k in range(n4):
        var xr = Float64(spectrum[s_off + 2 * k])
        var xi = Float64(spectrum[s_off + n2 - 1 - 2 * k])
        var c = imd.tw_re[k]
        var s = imd.tw_im[k]
        var rev = imd.bitrev[k]
        imd.buf_re[rev] = xr * c + xi * s
        imd.buf_im[rev] = xi * c - xr * s
    var ln = 2
    while ln <= n4:
        var half = ln // 2
        var step = n4 // ln
        var base = 0
        while base < n4:
            var tw = 0
            for j in range(half):
                var wr = imd.fft_re[tw]
                var wi = imd.fft_im[tw]
                tw += step
                var u = base + j
                var v = u + half
                var vr = imd.buf_re[v] * wr - imd.buf_im[v] * wi
                var vi = imd.buf_re[v] * wi + imd.buf_im[v] * wr
                imd.buf_re[v] = imd.buf_re[u] - vr
                imd.buf_im[v] = imd.buf_im[u] - vi
                imd.buf_re[u] += vr
                imd.buf_im[u] += vi
            base += ln
        ln <<= 1
    for k in range(n8):
        var p0r = imd.buf_re[k] * imd.tw_re[k] + imd.buf_im[k] * imd.tw_im[k]
        var p0i = imd.buf_im[k] * imd.tw_re[k] - imd.buf_re[k] * imd.tw_im[k]
        var k1 = k + n8
        var p1r = imd.buf_re[k1] * imd.tw_re[k1] + imd.buf_im[k1] * imd.tw_im[k1]
        var p1i = imd.buf_im[k1] * imd.tw_re[k1] - imd.buf_re[k1] * imd.tw_im[k1]
        var j2 = 2 * k
        out[o_off + j2] = Float32(p1r)
        out[o_off + n2 - 1 - j2] = Float32(-p1r)
        out[o_off + n4 + j2] = Float32(p0i)
        out[o_off + n4 - 1 - j2] = Float32(-p0i)
        out[o_off + n2 + j2] = Float32(p1i)
        out[o_off + n - 1 - j2] = Float32(p1i)
        out[o_off + n34 + j2] = Float32(-p0r)
        out[o_off + n34 - 1 - j2] = Float32(-p0r)


def apply_window(
    mut samples: List[Float32],
    s_off: Int,
    n: Int,
    long: Bool,
    prev_flag: Bool,
    next_flag: Bool,
    bs0: Int,
    win_short: List[Float32],
    win_long: List[Float32],
    has_long: Bool,
):
    """Windows `samples[s_off : s_off + n]` for a block of size `n`."""
    var n2 = n // 2
    var l_start: Int
    var l_end: Int
    if long and not prev_flag:
        l_start = n // 4 - bs0 // 4
        l_end = n // 4 + bs0 // 4
    else:
        l_start = 0
        l_end = n2
    var r_start: Int
    var r_end: Int
    if long and not next_flag:
        r_start = (3 * n) // 4 - bs0 // 4
        r_end = (3 * n) // 4 + bs0 // 4
    else:
        r_start = n2
        r_end = n
    var use_long_l = long and prev_flag and has_long
    var use_long_r = long and next_flag and has_long
    for i in range(0, l_start):
        samples[s_off + i] = 0.0
    var lw_len = len(win_long) if use_long_l else len(win_short)
    for i in range(l_end - l_start):
        if i >= lw_len:
            break
        var w = win_long[i] if use_long_l else win_short[i]
        samples[s_off + l_start + i] = samples[s_off + l_start + i] * w
    var rw_len = len(win_long) if use_long_r else len(win_short)
    var cnt = r_end - r_start
    for i in range(cnt):
        # zip with the reversed window: element i pairs with window[len - 1 - i]
        if i >= rw_len:
            break
        var idx = rw_len - 1 - i
        var w2 = win_long[idx] if use_long_r else win_short[idx]
        samples[s_off + r_start + i] = samples[s_off + r_start + i] * w2
    for i in range(r_end, n):
        samples[s_off + i] = 0.0


def sanitize(sample: Float32) -> Float32:
    if not is_finite_f32(sample):
        return Float32(0.0)
    return sample


def overlap_add_and_save(
    mut prev_right: List[Float32],
    has_prev: Bool,
    prev_n: Int,
    time: List[Float32],
    n: Int,
    channels: Int,
    max_half: Int,
    bs1: Int,
    mut out: List[Float32],
):
    var n2 = n // 2
    if has_prev:
        var prev_flat: Int
        var prev_ov: Int
        var cur_ov: Int
        var overlap: Int
        var cur_flat: Int
        if prev_n == n:
            prev_flat = 0
            prev_ov = 0
            cur_ov = 0
            overlap = n2
            cur_flat = n2
        elif prev_n < n:
            overlap = prev_n // 2
            cur_ov = n // 4 - prev_n // 4
            prev_flat = 0
            prev_ov = 0
            cur_flat = cur_ov + overlap
        else:
            prev_flat = prev_n // 4 - n // 4
            prev_ov = prev_flat
            cur_ov = 0
            overlap = n2
            cur_flat = n2
        for i in range(prev_flat):
            for c in range(channels):
                out.append(sanitize(prev_right[c * max_half + i]))
        for i in range(overlap):
            for c in range(channels):
                var s = prev_right[c * max_half + prev_ov + i] + time[c * bs1 + cur_ov + i]
                out.append(sanitize(s))
        for i in range(cur_flat, n2):
            for c in range(channels):
                out.append(sanitize(time[c * bs1 + i]))
    for c in range(channels):
        for i in range(n2):
            prev_right[c * max_half + i] = time[c * bs1 + n2 + i]


def inverse_couple(coupling_mag: List[Int], coupling_ang: List[Int], n2: Int, stride: Int, mut spectrum: List[Float32]):
    """Square-polar inverse coupling, applied in reverse step order (Vorbis I 4.3.6)."""
    var steps = len(coupling_mag)
    var s = steps - 1
    while s >= 0:
        var m_base = coupling_mag[s] * stride
        var a_base = coupling_ang[s] * stride
        for i in range(n2):
            var m = spectrum[m_base + i]
            var a = spectrum[a_base + i]
            var new_m: Float32
            var new_a: Float32
            if m > 0.0:
                if a > 0.0:
                    new_m = m
                    new_a = m - a
                else:
                    new_m = m + a
                    new_a = m
            elif a > 0.0:
                new_m = m
                new_a = m + a
            else:
                new_m = m - a
                new_a = m
            spectrum[m_base + i] = new_m
            spectrum[a_base + i] = new_a
        s -= 1
