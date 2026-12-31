// Golden driver for step 72.8: upstream mips/convert.rs and mips/srgb.rs are compiled unmodified via
// #[path]. `area` is a shim: only the identity-size branch of downsample_premul_to_srgb is driven.
// Upstream mips.rs `byte` (line 765), copied verbatim; srgb.rs calls it through super::byte.
pub(super) fn byte(v: f32) -> u8 {
    (v.clamp(0.0, 1.0) * 255.0).round() as u8
}

pub mod area {
    use crate::ImageError;

    pub fn downsample_premul_rgba_alive(
        _w: u32,
        _h: u32,
        _src: &[u8],
        _nw: u32,
        _nh: u32,
        _alive: &dyn Fn() -> bool,
    ) -> Option<Result<Vec<u8>, ImageError>> {
        panic!("area resampling is not part of the mips_convert golden")
    }
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/srgb.rs"]
pub mod srgb;

#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/convert.rs"]
pub mod convert;

// Re-exports the functions that upstream readback.rs imports from `super::mips`.
pub(crate) use convert::{downsample_premul_to_srgb, straight_rgba_for_gamut, straight_rgba_native};
