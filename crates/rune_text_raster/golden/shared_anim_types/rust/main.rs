// Golden driver for crates/rune_text_raster/shared/atlas_quad.mojo and shared/anim_types.mojo.
// IconKey and GlyphQuad (atlas_page and atlas_uv) are copied from crates/rune-text-raster/src/atlas.rs,
// IconCacheKey from crates/rune-text-types/src/icon/mod.rs, AnimState from
// crates/rune-text-raster/src/icon/anim/mod.rs (mod types), and Fx from crates/rune-motion/src/store.rs,
// because the upstream files depend on the whole raster crate. Outline is a stand-in (its contents are not read by atlas_page or atlas_uv).
// Inputs come from the same xorshift64 as the Mojo driver.

use std::hash::{Hash, Hasher};

pub const ATLAS_SIZE: u32 = 2048;

#[derive(Clone, Copy, Debug)]
pub struct Outline;

#[derive(Clone, Copy, Debug)]
pub struct GlyphQuad {
    pub rect: [f32; 4],
    pub uv: [f32; 2],
    pub ink: u32,
    pub byte: u32,
    pub color: u32,
    pub outline: Option<Outline>,
    pub lcd: bool,
}

impl GlyphQuad {
    pub fn atlas_page(&self) -> usize {
        self.uv[1] as usize / ATLAS_SIZE as usize
    }

    pub fn atlas_uv(&self) -> [f32; 2] {
        [self.uv[0], self.uv[1] - (self.atlas_page() * ATLAS_SIZE as usize) as f32]
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum IconCacheKey {
    Static(usize),
    Dynamic(u64),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct IconKey {
    pub icon: IconCacheKey,
    pub size: u32,
    pub stroke_scale: u16,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum AnimState {
    Moving,
    WaitingUntil(f64),
    Finished,
}

#[derive(Default)]
pub struct Fx(u64);
impl Hasher for Fx {
    fn write(&mut self, bytes: &[u8]) {
        let mut chunks = bytes.chunks_exact(8);
        for chunk in &mut chunks {
            self.add(u64::from_ne_bytes([
                chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
            ]));
        }
        let rem = chunks.remainder();
        if !rem.is_empty() {
            let mut tail = [0u8; 8];
            tail[..rem.len()].copy_from_slice(rem);
            self.add(u64::from_ne_bytes(tail));
        }
        self.add(bytes.len() as u64);
    }
    fn write_u8(&mut self, i: u8) {
        self.add(i as u64)
    }
    fn write_u16(&mut self, i: u16) {
        self.add(i as u64)
    }
    fn write_u32(&mut self, i: u32) {
        self.add(i as u64)
    }
    fn write_u64(&mut self, i: u64) {
        self.add(i)
    }
    fn write_usize(&mut self, i: usize) {
        self.add(i as u64)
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

fn draw(st: &mut u64) -> u64 {
    *st ^= *st << 13;
    *st ^= *st >> 7;
    *st ^= *st << 17;
    *st
}

fn main() {
    let mut st: u64 = 88172645463325252;
    for i in 0..1500usize {
        // IconKey: Fx hash of the derived Hash, and equality against a copy with a new stroke.
        let kind = draw(&mut st) & 1;
        let addr = draw(&mut st);
        let size = draw(&mut st) as u32;
        let stroke = draw(&mut st) as u16;
        let icon = if kind == 0 {
            IconCacheKey::Static(addr as usize)
        } else {
            IconCacheKey::Dynamic(addr)
        };
        let key = IconKey { icon, size, stroke_scale: stroke };
        let mut fx = Fx::default();
        key.hash(&mut fx);
        println!("key {} {}", i, fx.finish());
        let key2 = IconKey { icon, size, stroke_scale: stroke ^ ((draw(&mut st) & 1) as u16) };
        println!("keyeq {} {}", i, (key == key2) as u8);

        // atlas_page and atlas_uv over uv values that include negatives and several pages.
        let d1 = draw(&mut st);
        let d2 = draw(&mut st);
        let d3 = draw(&mut st);
        let uv0 = (d1 % 40960) as f32 / 8.0 - 1000.0;
        let uv1 = ((d2 % 7) * 2048) as f32 + (d3 % 40960) as f32 / 8.0 - 1000.0;
        let q = GlyphQuad { rect: [0.0; 4], uv: [uv0, uv1], ink: 0, byte: 0, color: 0, outline: None, lcd: false };
        let uv = q.atlas_uv();
        println!("quad {} {} {} {}", i, q.atlas_page(), uv[0].to_bits(), uv[1].to_bits());

        // AnimState equality, including the f64 payload.
        let k1 = draw(&mut st) % 3;
        let p1 = (draw(&mut st) % 1000) as f64 / 7.0;
        let a = match k1 {
            0 => AnimState::Moving,
            1 => AnimState::WaitingUntil(p1),
            _ => AnimState::Finished,
        };
        let same = draw(&mut st) & 1 == 0;
        let k2 = draw(&mut st) % 3;
        let p2 = if same { p1 } else { (draw(&mut st) % 1000) as f64 / 7.0 };
        let b = match k2 {
            0 => AnimState::Moving,
            1 => AnimState::WaitingUntil(p2),
            _ => AnimState::Finished,
        };
        println!("anim {} {}", i, (a == b) as u8);
    }
}
