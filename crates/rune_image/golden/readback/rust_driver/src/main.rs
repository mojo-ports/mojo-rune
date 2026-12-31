#![allow(dead_code, unused_imports)]
// Golden driver for step 72.10 (readback): prints the same text as golden/readback/golden_readback.mojo.
// The free functions of upstream readback.rs (everything before `impl Image`) are included verbatim by
// run.sh, which writes them to a temp file named by GOLDEN_READBACK_FREE. The `impl Image` methods need
// the ImageCache, so their bodies are copied in `frame0` and `mip_to_rgba_of` below (marked verbatim).
// Inputs come from the same LCG as the Mojo driver. Downsampling inputs are not generated (the area
// resampler is not in this golden); intrinsic sizes are never smaller than the mip-0 size.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ColorGamut {
    Srgb,
    DisplayP3,
    Bt2020,
}

pub const MAX_SIDE: u32 = 8192;

#[derive(Debug)]
pub struct ImageError(pub String);

pub struct Image;

pub struct Blocks;

impl Blocks {
    // The golden never builds a block-compressed Decoded, so this is unreachable.
    pub fn decode_level_straight_rgba(&self, _level: usize, _g: ColorGamut, _b: bool) -> Option<(u32, u32, Vec<u8>)> {
        None
    }
}

pub struct Mip {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

pub struct MipChain {
    levels: Vec<Mip>,
}

impl MipChain {
    fn first(&self) -> Option<&Mip> {
        self.levels.first()
    }
    fn get(&self, level: usize) -> Option<&Mip> {
        self.levels.get(level)
    }
    fn len(&self) -> usize {
        self.levels.len()
    }
}

pub struct Decoded {
    pub blocks: Option<Box<Blocks>>,
    pub mips: MipChain,
    pub intrinsic: Option<[f32; 2]>,
    pub gamut: ColorGamut,
}

mod mips;

mod readback {
    include!(env!("GOLDEN_READBACK_FREE"));
}

use readback::{CopyPixels, with_decoded_copy_pixels, decoded_to_rgba};
use mips::{straight_rgba_for_gamut, straight_rgba_native};

struct Lcg(u64);

impl Lcg {
    fn next(&mut self, m: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 >> 8) % m
    }
}

fn hex(out: &[u8]) -> String {
    out.iter().map(|b| format!("{b:02x}")).collect()
}

fn gamut_of(gi: usize) -> ColorGamut {
    match gi {
        0 => ColorGamut::Srgb,
        1 => ColorGamut::DisplayP3,
        _ => ColorGamut::Bt2020,
    }
}

fn gamut_index(g: ColorGamut) -> usize {
    match g {
        ColorGamut::Srgb => 0,
        ColorGamut::DisplayP3 => 1,
        ColorGamut::Bt2020 => 2,
    }
}

// Verbatim body of `Image::frame_rgba`'s `frame0` closure, non-block branch (readback.rs).
fn frame0(decoded: &Decoded) -> Option<(u32, u32, Vec<u8>)> {
    let mip = decoded.mips.first()?;
    Some((mip.width, mip.height, straight_rgba_native(&mip.pixels)))
}

// Verbatim body of `Image::mip_to_rgba`'s `decode_mip` closure, non-block branch (readback.rs).
fn mip_to_rgba_of(decoded: &Decoded, level: usize) -> Option<(u32, u32, Vec<u8>)> {
    let mip = decoded.mips.get(level)?;
    Some((mip.width, mip.height, straight_rgba_for_gamut(&mip.pixels, decoded.gamut)))
}

fn copy_text(c: CopyPixels<'_>) -> String {
    match c {
        CopyPixels::Straight { width, height, bytes } => format!("straight {width} {height} {}", hex(&bytes)),
        CopyPixels::PremulMip0 { width, height, bytes } => format!("premul {width} {height} {}", hex(bytes)),
    }
}

fn main() {
    let mut rng = Lcg(1);
    for idx in 0..300usize {
        let w = 1 + rng.next(6) as u32;
        let h = 1 + rng.next(6) as u32;
        let gi = rng.next(3) as usize;
        let n = (w * h * 4) as usize;
        let mut px: Vec<u8> = (0..n).map(|_| rng.next(256) as u8).collect();
        for p in 0..(w * h) as usize {
            let sel = rng.next(4);
            if sel == 0 {
                px[p * 4 + 3] = 0;
            } else if sel == 1 {
                px[p * 4 + 3] = 255;
            } else {
                px[p * 4 + 3] = rng.next(256) as u8;
            }
        }
        let isel = rng.next(3);
        let intrinsic = if isel == 0 {
            None
        } else if isel == 1 {
            Some([w as f32, h as f32])
        } else {
            let iw = w as f32 + rng.next(3) as f32;
            let ih = h as f32 + rng.next(3) as f32;
            Some([iw, ih])
        };
        // Single-level chain (`with_mips(false)`): the golden does not build sub-mips (step 72 lazy part).
        let d = Decoded {
            blocks: None,
            mips: MipChain { levels: vec![Mip { width: w, height: h, pixels: px }] },
            intrinsic,
            gamut: gamut_of(gi),
        };
        let gx = gamut_index(d.gamut);
        match with_decoded_copy_pixels(&d, copy_text) {
            Some(t) => println!("copy {idx} {gx} {t}"),
            None => println!("copy {idx} {gx} none"),
        }
        match decoded_to_rgba(&d) {
            Some((rw, rh, rgba)) => println!("rgba {idx} {gx} {rw} {rh} {}", hex(&rgba)),
            None => println!("rgba {idx} {gx} none"),
        }
        match frame0(&d) {
            Some((fw, fh, rgba)) => println!("frame0 {idx} {gx} {fw} {fh} {}", hex(&rgba)),
            None => println!("frame0 {idx} {gx} none"),
        }
        println!("count {idx} {gx} {}", d.mips.len());
        for level in 0..=1usize {
            match mip_to_rgba_of(&d, level) {
                Some((mw, mh, rgba)) => println!("mip {idx} {gx} {level} {mw} {mh} {}", hex(&rgba)),
                None => println!("mip {idx} {gx} {level} none"),
            }
        }
    }
}
