// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification stand-in)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Lines 11-109 (constants and SFB tables), 236-266 (short_or_mixed_bands) and 282-376 (requantize and
// helpers) copied verbatim from upstream mp3/requant_stereo.rs; the rest of that file is not needed.
#![allow(dead_code)]
use core::f64::consts::SQRT_2;
use super::header::FrameHeader;
use super::{BlockType, GranuleChannel};

const INV_IS_POS_MPEG1: u8 = 7;
const INV_IS_POS_MPEG2: u8 = 31;
/// `floor(2/3 * (1023 << 52))` for initial IEEE-754 `f64` cube-root seed.
const CBRT_BIAS: u64 = 0x2AA0_0000_0000_0000;

/// `2^(k / 4)` for `k = 0..4`.
const POW2_QUARTER_FRAC: [f64; 4] = [1.0, 1.189207115002721, SQRT_2, 1.681792830507429];

/// ISO/IEC 11172-3 Table B.4 `(slen1, slen2)` scalefactor bit widths for MPEG-1.
static SLEN_MPEG1: [(u32, u32); 16] = [
    (0, 0),
    (0, 1),
    (0, 2),
    (0, 3),
    (3, 0),
    (1, 1),
    (1, 2),
    (1, 3),
    (2, 1),
    (2, 2),
    (2, 3),
    (3, 1),
    (3, 2),
    (3, 3),
    (4, 2),
    (4, 3),
];

/// ISO/IEC 13818-3 `nr_of_sfb_block` counts indexed by `[partition][block_kind]`.
static NSFB_MPEG2: [[[usize; 4]; 3]; 6] = [
    [[7, 7, 7, 0], [12, 12, 12, 0], [6, 15, 12, 0]],
    [[6, 6, 6, 3], [12, 9, 9, 6], [6, 12, 9, 6]],
    [[8, 8, 5, 0], [15, 12, 9, 0], [6, 18, 9, 0]],
    [[6, 5, 5, 5], [9, 9, 9, 9], [6, 9, 9, 9]],
    [[6, 5, 7, 3], [9, 9, 12, 6], [6, 9, 12, 6]],
    [[11, 10, 0, 0], [18, 18, 0, 0], [15, 18, 0, 0]],
];

/// ISO/IEC 11172-3 Table B.6 pre-emphasis offsets for long scalefactor bands.
const PRETAB: [u8; 22] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 3, 2, 0,
];

/// Long-block scalefactor band boundaries indexed by `sample_rate_idx` (0..9).
pub(super) static SFB_LONG: [[usize; 23]; 9] = [
    [
        0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 52, 62, 74, 90, 110, 134, 162, 196, 238, 288, 342,
        418, 576,
    ],
    [
        0, 4, 8, 12, 16, 20, 24, 30, 36, 42, 50, 60, 72, 88, 106, 128, 156, 190, 230, 276, 330,
        384, 576,
    ],
    [
        0, 4, 8, 12, 16, 20, 24, 30, 36, 44, 54, 66, 82, 102, 126, 156, 194, 240, 296, 364, 448,
        550, 576,
    ],
    [
        0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464,
        522, 576,
    ],
    [
        0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 114, 136, 162, 194, 232, 278, 332, 394, 464,
        540, 576,
    ],
    [
        0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464,
        522, 576,
    ],
    [
        0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464,
        522, 576,
    ],
    [
        0, 6, 12, 18, 24, 30, 36, 44, 54, 66, 80, 96, 116, 140, 168, 200, 238, 284, 336, 396, 464,
        522, 576,
    ],
    [
        0, 12, 24, 36, 48, 60, 72, 88, 108, 132, 160, 192, 232, 280, 336, 400, 476, 566, 568, 570,
        572, 574, 576,
    ],
];

/// Per-window short scalefactor band widths (13 bands × 3 interleaved windows = 39 entries).
static SFB_SHORT_WIDTHS: [[usize; 13]; 9] = [
    [4, 4, 4, 4, 6, 8, 10, 12, 14, 18, 22, 30, 56],
    [4, 4, 4, 4, 6, 6, 10, 12, 14, 16, 20, 26, 66],
    [4, 4, 4, 4, 6, 8, 12, 16, 20, 26, 34, 42, 12],
    [4, 4, 4, 6, 6, 8, 10, 14, 18, 26, 32, 42, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 32, 44, 12],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [8, 8, 8, 12, 16, 20, 24, 28, 36, 2, 2, 2, 26],
];

/// Number of leading long bands in a mixed block per `sample_rate_idx` (ending at sample 36 for
/// 11.025–48 kHz and sample 72 for 8 kHz; hybrid IMDCT and alias reduction still split at 36).
pub(super) const SFB_MIXED_SWITCH: [usize; 9] = [8, 8, 8, 6, 6, 6, 6, 6, 6];

pub(super) fn short_or_mixed_bands(sr_idx: usize, is_mixed: bool) -> ([usize; 40], usize) {
    let mut out = [0usize; 40];
    if !is_mixed {
        let mut cur = 0usize;
        let mut len = 1usize;
        for &w in &SFB_SHORT_WIDTHS[sr_idx] {
            for _ in 0..3 {
                cur += w;
                out[len] = cur;
                len += 1;
            }
        }
        return (out, len);
    }

    let sw = SFB_MIXED_SWITCH[sr_idx];
    let mut len = sw + 1;
    out[..len].copy_from_slice(&SFB_LONG[sr_idx][..len]);
    let mut cur = out[sw];
    for &w in &SFB_SHORT_WIDTHS[sr_idx][3..] {
        for _ in 0..3 {
            cur += w;
            out[len] = cur;
            len += 1;
        }
    }
    (out, len)
}

/// Computes `x^(4/3)` in pure `core` via an IEEE-754 cube-root seed and four Halley iterations in
/// `f64`. Bit-exact in `f32` across all Layer III Huffman magnitudes `0..=8206`.

fn pow2_quarter(quarter: i32) -> f64 {
    if quarter < -4088 {
        return 0.0;
    }
    if quarter > 4092 {
        return f64::INFINITY;
    }
    let whole = quarter.div_euclid(4);
    let rem = quarter.rem_euclid(4) as usize;
    let exp_bits = ((whole + 1023) as u64) << 52;
    f64::from_bits(exp_bits) * POW2_QUARTER_FRAC[rem]
}

#[inline]
fn is_ratios_mpeg2(scale_bit: u16, pos: u8) -> (f32, f32) {
    let step = if (scale_bit & 1) != 0 { -2 } else { -1 };
    let p = i32::from(pos);
    if (pos & 1) != 0 {
        (pow2_quarter(step * ((p + 1) >> 1)) as f32, 1.0)
    } else {
        (1.0, pow2_quarter(step * (p >> 1)) as f32)
    }
}

fn requantize_long(channel: &GranuleChannel, bands: &[usize], buf: &mut [f32; 576]) {
    let a = i32::from(channel.global_gain) - 210;
    let shift = if channel.scalefac_scale { 2 } else { 1 };
    let n_bands = bands.len().saturating_sub(1);
    for i in 0..n_bands {
        let start = bands[i];
        if start >= channel.rzero {
            break;
        }
        let end = bands[i + 1].min(channel.rzero);
        let pre = if channel.preflag && i < PRETAB.len() {
            PRETAB[i]
        } else {
            0
        };
        let b = (i32::from(channel.scalefacs[i]) + i32::from(pre)) << shift;
        let gain = pow2_quarter(a - b) as f32;
        for sample in &mut buf[start..end] {
            *sample *= gain;
        }
    }
}

fn requantize_short(
    channel: &GranuleChannel,
    bands: &[usize],
    sf_offset: usize,
    buf: &mut [f32; 576],
) {
    let base = i32::from(channel.global_gain) - 210;
    let a = [
        base - 8 * i32::from(channel.subblock_gain[0]),
        base - 8 * i32::from(channel.subblock_gain[1]),
        base - 8 * i32::from(channel.subblock_gain[2]),
    ];
    let shift = if channel.scalefac_scale { 2 } else { 1 };
    let n_bands = bands.len().saturating_sub(1);
    for i in 0..n_bands {
        let start = bands[i];
        if start >= channel.rzero {
            break;
        }
        let end = bands[i + 1].min(channel.rzero);
        let b = i32::from(channel.scalefacs[sf_offset + i]) << shift;
        let gain = pow2_quarter(a[i % 3] - b) as f32;
        for sample in &mut buf[start..end] {
            *sample *= gain;
        }
    }
}

/// Applies Layer III global gain, subblock gain, scalefactor, and pre-emphasis scaling to `buf`.
pub(super) fn requantize(header: &FrameHeader, channel: &GranuleChannel, buf: &mut [f32; 576]) {
    match channel.block_type {
        BlockType::Short { is_mixed: false } => {
            let (bands, len) = short_or_mixed_bands(header.sample_rate_idx, false);
            requantize_short(channel, &bands[..len], 0, buf);
        }
        BlockType::Short { is_mixed: true } => {
            let (bands, len) = short_or_mixed_bands(header.sample_rate_idx, true);
            let sw = SFB_MIXED_SWITCH[header.sample_rate_idx];
            // Include `sw` so the last long band (ending at 36, or 72 at 8 kHz) is scaled.
            requantize_long(channel, &bands[..sw + 1], buf);
            requantize_short(channel, &bands[sw..len], sw, buf);
        }
        BlockType::Long | BlockType::Start | BlockType::End => {
            requantize_long(channel, &SFB_LONG[header.sample_rate_idx], buf);
        }
    }
}

