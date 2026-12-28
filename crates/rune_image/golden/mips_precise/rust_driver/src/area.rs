// Shim for golden/mips_precise: items copied verbatim from upstream mips/area.rs (lines 22-24, 33-43, 53-73, 386-394, 476-483).
use crate::ImageError;
pub(super) const ALIVE_ROW_STRIDE: u32 = 32;
/// Source-row polling interval inside large vertical filter spans or opaque pre-scans.
pub(super) const ALIVE_SRC_STRIDE: usize = 64;
fn oom_err() -> ImageError {
    ImageError("out of memory allocating RGBA resampling buffer".into())
}

/// Fallibly allocates a zero-initialized scratch vector of `len` elements.
pub(super) fn try_vec_zeroed<T: Copy>(len: usize, zero: T) -> Result<Vec<T>, ImageError> {
    let mut v = Vec::new();
    v.try_reserve_exact(len).map_err(|_| oom_err())?;
    v.resize(len, zero);
    Ok(v)
}
pub(super) trait SourcePixel: Copy {
    const OPAQUE: bool;
    fn rgb(&self) -> [u8; 3];
    fn alpha_u8(&self) -> u8;
}

impl SourcePixel for [u8; 4] {
    const OPAQUE: bool = false;
    #[inline(always)]
    fn rgb(&self) -> [u8; 3] { [self[0], self[1], self[2]] }
    #[inline(always)]
    fn alpha_u8(&self) -> u8 { self[3] }
}

impl SourcePixel for [u8; 3] {
    const OPAQUE: bool = true;
    #[inline(always)]
    fn rgb(&self) -> [u8; 3] { *self }
    #[inline(always)]
    fn alpha_u8(&self) -> u8 { 255 }
}
pub(super) fn alloc_rgba_out(nw: u32, nh: u32) -> Result<Vec<u8>, ImageError> {
    let len = usize::try_from(nw)
        .ok()
        .and_then(|w| usize::try_from(nh).ok().and_then(|h| w.checked_mul(h)?.checked_mul(4)))
        .ok_or_else(|| ImageError("RGBA output dimensions overflow buffer size".into()))?;
    let mut out = Vec::new();
    out.try_reserve_exact(len).map_err(|_| oom_err())?;
    Ok(out)
}
/// Source and destination dimensions for a separable area resampling pass.
#[derive(Clone, Copy)]
pub(super) struct ResampleDims {
    pub(super) w: u32,
    pub(super) h: u32,
    pub(super) nw: u32,
    pub(super) nh: u32,
}
