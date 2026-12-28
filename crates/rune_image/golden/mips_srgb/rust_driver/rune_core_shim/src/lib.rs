// Stand-in for the `rune_core::color` items that upstream mips/srgb.rs calls. The two bodies are
// copied verbatim from upstream crates/rune-motion/src/value.rs (srgb_decode, srgb_encode), so the
// upstream rune-core crate and its workspace are not needed to build the golden.
pub mod color {
    #[inline]
    pub fn srgb_decode(c: f32) -> f32 {
        if c <= 0.040_45 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    }

    #[inline]
    pub fn srgb_encode(c: f32) -> f32 {
        if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
    }
}
