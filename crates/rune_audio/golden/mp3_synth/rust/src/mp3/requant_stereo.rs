// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/requant_stereo.rs (verification stand-in)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Lines 55-109 (SFB tables) and 236-263 (short_or_mixed_bands) copied verbatim from upstream; nothing else from requant_stereo.rs is needed by synth.rs.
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
