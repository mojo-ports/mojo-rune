// Stand-in for the `rune_core::color` items that upstream mips/srgb.rs and mips/convert.rs call.
// srgb_decode/srgb_encode are copied from upstream crates/rune-motion/src/value.rs; the two
// gamut matrices are copied verbatim from upstream crates/rune-core/src/color.rs (lines 91-110).
pub mod color {
    #[inline]
    pub fn srgb_decode(c: f32) -> f32 {
        if c <= 0.040_45 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    }

    #[inline]
    pub fn srgb_encode(c: f32) -> f32 {
        if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
    }

    #[inline]
    pub fn linear_p3_to_srgb([r, g, b]: [f32; 3]) -> [f32; 3] {
        [
            1.224_940_2 * r - 0.224_940_18 * g,
            -0.042_056_955 * r + 1.042_057 * g,
            -0.019_637_555 * r - 0.078_636_05 * g + 1.098_273_6 * b,
        ]
    }

    #[inline]
    pub fn linear_bt2020_to_srgb([r, g, b]: [f32; 3]) -> [f32; 3] {
        [
            1.660_491 * r - 0.587_641_1 * g - 0.072_849_86 * b,
            -0.124_550_48 * r + 1.132_899_9 * g - 0.008_349_422 * b,
            -0.018_150_764 * r - 0.100_578_9 * g + 1.118_729_7 * b,
        ]
    }
}
