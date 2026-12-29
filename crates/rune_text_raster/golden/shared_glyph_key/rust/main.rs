// Golden driver for crates/rune_text_raster/shared/glyph_key.mojo.
// The GlyphKey struct, its Hash impl and its bitfield impl below are copied verbatim from
// crates/rune-text-raster/src/atlas.rs (lines 39-63) and src/atlas/fill/key.rs, because the
// upstream file depends on the whole raster crate. Fx is copied from crates/rune-motion/src/store.rs
// (the write_u64 and finish path that Hash uses). Inputs come from the same xorshift64 as the Mojo driver.

use std::hash::Hasher as _;

#[derive(Default)]
pub struct Fx(u64);
impl std::hash::Hasher for Fx {
    fn write(&mut self, _bytes: &[u8]) {
        unreachable!("GlyphKey hashes only through write_u64")
    }
    fn write_u64(&mut self, i: u64) {
        self.add(i)
    }
    fn finish(&self) -> u64 {
        self.0
    }
}
impl Fx {
    #[inline]
    fn add(&mut self, i: u64) {
        self.0 = (self.0.rotate_left(5) ^ i).wrapping_mul(0x51_7c_c1_b7_27_22_0a_95);
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GlyphKey {
    pub font: u64,
    pub coords: u64,
    pub size: u32,
    pub dilation: u32,
    meta: u64,
}
impl std::hash::Hash for GlyphKey {
    #[inline]
    fn hash<H: std::hash::Hasher>(&self, state: &mut H) {
        state.write_u64(self.meta.rotate_left(32));
        state.write_u64(self.font);
        state.write_u64(self.coords);
        state.write_u64(u64::from(self.size) | (u64::from(self.dilation) << 32));
    }
}

impl GlyphKey {
    pub const MAX_GLYPH: u32 = (1 << 24) - 1;
    pub const MAX_SUBPX: u8 = (1 << 6) - 1;
    pub const MAX_SUBPY: u8 = (1 << 2) - 1;
    pub const MAX_SKEW: u8 = (1 << 6) - 1;
    const COLOR_BIT: u64 = 1u64 << 63;
    const COLOR_META_MASK: u64 = (1u64 << 40) - 1;

    #[allow(clippy::too_many_arguments)]
    #[inline]
    pub const fn from_raw(
        font: u64,
        index: u32,
        glyph: u32,
        size: u32,
        coords: u64,
        subpx: u8,
        subpy: u8,
        dilation: u32,
        apple: u8,
        skew: u8,
        bold: bool,
        color: bool,
    ) -> Self {
        let mut meta = (glyph & Self::MAX_GLYPH) as u64;
        meta |= ((index & 0xFFFF) as u64) << 24;
        meta |= ((subpx & Self::MAX_SUBPX) as u64) << 40;
        meta |= ((subpy & Self::MAX_SUBPY) as u64) << 46;
        meta |= (apple as u64) << 48;
        meta |= ((skew & Self::MAX_SKEW) as u64) << 56;
        if bold {
            meta |= 1u64 << 62;
        }
        if color {
            meta |= Self::COLOR_BIT;
        }
        Self {
            font,
            coords,
            size,
            dilation,
            meta,
        }
    }

    #[allow(clippy::too_many_arguments)]
    #[inline]
    pub fn new(
        font: u64,
        index: u32,
        glyph: u32,
        size: u32,
        coords: u64,
        subpx: u8,
        subpy: u8,
        dilation: u32,
        apple: u8,
        skew: u8,
        bold: bool,
    ) -> Self {
        debug_assert!(glyph <= Self::MAX_GLYPH && index <= u32::from(u16::MAX));
        debug_assert!(
            subpx <= Self::MAX_SUBPX && subpy <= Self::MAX_SUBPY && skew <= Self::MAX_SKEW
        );
        Self::from_raw(
            font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold, false,
        )
    }

    #[inline]
    pub const fn for_color(self) -> Self {
        Self {
            dilation: 0,
            meta: self.meta & Self::COLOR_META_MASK,
            ..self
        }
    }

    #[inline]
    pub const fn with_font(self, font: u64, color: bool) -> Self {
        let meta = if color {
            self.meta | Self::COLOR_BIT
        } else {
            self.meta & !Self::COLOR_BIT
        };
        Self { font, meta, ..self }
    }

    #[inline]
    pub fn with_glyph(self, glyph: u32) -> Self {
        debug_assert!(glyph <= Self::MAX_GLYPH);
        Self {
            meta: (self.meta & !u64::from(Self::MAX_GLYPH)) | u64::from(glyph & Self::MAX_GLYPH),
            ..self
        }
    }

    #[inline]
    pub const fn glyph(self) -> u32 {
        (self.meta & 0x00FF_FFFF) as u32
    }
    #[inline]
    pub const fn index(self) -> u32 {
        ((self.meta >> 24) & 0xFFFF) as u32
    }
    #[inline]
    pub const fn subpx(self) -> u8 {
        ((self.meta >> 40) & 0x3F) as u8
    }
    #[inline]
    pub const fn subpy(self) -> u8 {
        ((self.meta >> 46) & 0x03) as u8
    }
    #[inline]
    pub const fn apple(self) -> u8 {
        ((self.meta >> 48) & 0xFF) as u8
    }
    #[inline]
    pub const fn skew(self) -> u8 {
        ((self.meta >> 56) & 0x3F) as u8
    }
    #[inline]
    pub const fn bold(self) -> bool {
        (self.meta & (1u64 << 62)) != 0
    }
    #[inline]
    pub const fn color(self) -> bool {
        (self.meta & Self::COLOR_BIT) != 0
    }
}

fn draw(st: &mut u64) -> u64 {
    *st ^= *st << 13;
    *st ^= *st >> 7;
    *st ^= *st << 17;
    *st
}

fn fx_of(key: &GlyphKey) -> u64 {
    let mut h = Fx::default();
    std::hash::Hash::hash(key, &mut h);
    h.finish()
}

fn main() {
    let mut st: u64 = 88172645463325252;
    for i in 0..1500u32 {
        let font = draw(&mut st);
        let coords = draw(&mut st);
        let index = (draw(&mut st) & 0xFFFF) as u32;
        let glyph = (draw(&mut st) & 0xFF_FFFF) as u32;
        let size = (draw(&mut st) & 0xFFFF_FFFF) as u32;
        let dilation = (draw(&mut st) & 0xFFFF_FFFF) as u32;
        let subpx = (draw(&mut st) & 63) as u8;
        let subpy = (draw(&mut st) & 3) as u8;
        let apple = (draw(&mut st) & 0xFF) as u8;
        let skew = (draw(&mut st) & 63) as u8;
        let bold = draw(&mut st) & 1 == 1;
        let color = draw(&mut st) & 1 == 1;
        let font2 = draw(&mut st);
        let glyph2 = (draw(&mut st) & 0xFF_FFFF) as u32;

        let key = GlyphKey::new(font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold);
        println!(
            "new {} {} {} {} {} {} {} {} {} {} {} {} {} {} {}",
            i,
            key.font,
            key.coords,
            key.size,
            key.dilation,
            key.glyph(),
            key.index(),
            key.subpx(),
            key.subpy(),
            key.apple(),
            key.skew(),
            key.bold() as u8,
            key.color() as u8,
            key.meta,
            fx_of(&key)
        );

        let raw = GlyphKey::from_raw(font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold, color);
        println!("raw {} {} {} {} {} {}", i, raw.meta, fx_of(&raw), raw.bold() as u8, raw.color() as u8, raw.glyph());

        let fc = raw.for_color();
        println!("fc {} {} {} {} {}", i, fc.meta, fx_of(&fc), fc.dilation, fc.color() as u8);

        let wf = raw.with_font(font2, !color);
        println!("wf {} {} {} {} {}", i, wf.font, wf.meta, fx_of(&wf), wf.color() as u8);

        let wg = raw.with_glyph(glyph2);
        println!("wg {} {} {} {}", i, wg.meta, fx_of(&wg), wg.glyph());
    }
}
