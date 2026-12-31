#![allow(dead_code, unused_imports, unused_variables)]
// Golden driver for step 73.16: compiles upstream ktx2/mod.rs unmodified and prints the same text as
// golden/ktx2/golden_ktx2.mojo. The crate-root items below stand in for the upstream crate items the
// pure decode path needs. BlockMipChain::from_blocks is a stub that performs no validation (the Mojo
// side validates with its own port of block_chain_from_blocks; the synthetic cases avoid its errors).

use std::sync::Arc;

#[derive(Debug, Clone)]
pub struct ImageError(pub String);

pub const MAX_SIDE: u32 = 8192;
pub const MAX_ALLOC: u64 = 256 * 1024 * 1024;
pub const MAX_PIXELS: u64 = 8192 * 8192;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ColorGamut {
    Srgb,
    DisplayP3,
    Bt2020,
}

#[derive(Debug)]
pub struct DecodeFailure(pub String);

impl DecodeFailure {
    pub fn from<T: std::fmt::Debug>(v: T) -> Self {
        DecodeFailure(format!("{v:?}"))
    }
    pub fn not_found(msg: String) -> Self {
        DecodeFailure(msg)
    }
}

pub struct State;

#[derive(Debug, Clone, Copy)]
pub struct ImageLimits {
    pub max_side_v: u32,
    pub max_pixels_v: u64,
    pub max_alloc_v: u64,
    pub max_source_side_v: Option<u32>,
    pub max_source_pixels_v: Option<u64>,
    pub mips_v: bool,
}

impl ImageLimits {
    pub fn max_side(&self) -> u32 {
        self.max_side_v
    }
    pub fn max_pixels(&self) -> u64 {
        self.max_pixels_v
    }
    pub fn max_alloc(&self) -> u64 {
        self.max_alloc_v
    }
    pub fn max_source_side(&self) -> u32 {
        self.max_source_side_v.unwrap_or(self.max_side_v)
    }
    pub fn max_source_pixels(&self) -> u64 {
        self.max_source_pixels_v.unwrap_or(self.max_pixels_v)
    }
    pub fn mips(&self) -> bool {
        self.mips_v
    }
}

pub struct Decoded {
    pub size: [u32; 2],
    pub levels: Vec<Arc<[u8]>>,
    pub srgb: bool,
    pub premultiplied: bool,
}

pub mod mips {
    // Upstream mips.rs mip_dimensions (copied body; the module itself is not built here).
    pub fn mip_dimensions(mut w: u32, mut h: u32, level: usize) -> (u32, u32) {
        for _ in 0..level {
            if w == 1 && h == 1 {
                break;
            }
            w = (w / 2).max(1);
            h = (h / 2).max(1);
        }
        (w, h)
    }
}

pub mod blocks {
    use super::*;

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    pub enum BlockFormat {
        Astc { w: u8, h: u8 },
        Bc7,
    }

    impl BlockFormat {
        pub const fn block_dimensions(self) -> (u32, u32) {
            match self {
                BlockFormat::Astc { w, h } => (w as u32, h as u32),
                BlockFormat::Bc7 => (4, 4),
            }
        }
        pub fn level_byte_len(self, width: u32, height: u32) -> Option<usize> {
            if width == 0 || height == 0 {
                return None;
            }
            let (bw, bh) = self.block_dimensions();
            let bx = usize::try_from(width.div_ceil(bw)).ok()?;
            let by = usize::try_from(height.div_ceil(bh)).ok()?;
            bx.checked_mul(by)?.checked_mul(16)
        }
    }

    pub struct Blocks {
        pub format: BlockFormat,
        pub size: [u32; 2],
        pub levels: Vec<Arc<[u8]>>,
        pub gamut: ColorGamut,
        pub srgb: bool,
        pub premultiplied: bool,
    }

    pub(crate) fn checked_rgba_bytes(w: u32, h: u32, _max: u64) -> Result<usize, ImageError> {
        Ok((w as usize) * (h as usize) * 4)
    }

    pub struct BlockMipChain;

    impl BlockMipChain {
        pub(crate) fn from_blocks(blocks: Blocks, _limits: ImageLimits) -> Result<Decoded, ImageError> {
            Ok(Decoded {
                size: blocks.size,
                levels: blocks.levels,
                srgb: blocks.srgb,
                premultiplied: blocks.premultiplied,
            })
        }
    }
}

// Stand-in for upstream header.rs `le_u32` (private there; ktx2_probe.rs calls `super::le_u32`).
pub(crate) fn le_u32(bytes: &[u8], at: usize) -> Option<u32> {
    let s: [u8; 4] = bytes.get(at..at.checked_add(4)?)?.try_into().ok()?;
    Some(u32::from_le_bytes(s))
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/header/ktx2_probe.rs"]
mod ktx2_probe;

pub mod header {
    pub(crate) use crate::ktx2_probe;
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/ktx2/mod.rs"]
mod ktx2;

fn hex64(u: u64) -> String {
    format!("{u:016x}")
}

fn fnv(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xCBF2_9CE4_8422_2325;
    for &b in bytes {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0000_0100_0000_01B3);
    }
    h
}

fn push_u32(b: &mut Vec<u8>, v: u32) {
    b.extend_from_slice(&v.to_le_bytes());
}

fn push_u64(b: &mut Vec<u8>, v: u64) {
    b.extend_from_slice(&v.to_le_bytes());
}

fn cstr(s: &str) -> Vec<u8> {
    let mut v = s.as_bytes().to_vec();
    v.push(0);
    v
}

fn joined(a: &str, b: &str) -> Vec<u8> {
    let mut v = cstr(a);
    v.extend_from_slice(&cstr(b));
    v
}

fn kv_entry(entry: &[u8], pad: u8) -> Vec<u8> {
    let mut out = Vec::new();
    push_u32(&mut out, entry.len() as u32);
    out.extend_from_slice(entry);
    while out.len() % 4 != 0 {
        out.push(pad);
    }
    out
}

fn make_dfd(transfer: u32, primaries: u32, flags: u32) -> Vec<u8> {
    let mut out = Vec::new();
    push_u32(&mut out, 28);
    push_u32(&mut out, 0);
    push_u32(&mut out, (24 << 16) | 2);
    push_u32(&mut out, (primaries << 8) | (transfer << 16) | (flags << 24));
    push_u32(&mut out, 0);
    push_u32(&mut out, 0);
    push_u32(&mut out, 0);
    out
}

fn payload(level: usize, n: usize) -> Vec<u8> {
    (0..n).map(|j| ((level * 37 + j * 11 + 5) % 256) as u8).collect()
}

fn block_len(bw: usize, bh: usize, w: usize, h: usize) -> usize {
    w.div_ceil(bw) * h.div_ceil(bh) * 16
}

#[allow(clippy::too_many_arguments)]
fn build(
    vk: u32,
    w: u32,
    h: u32,
    level_count: usize,
    type_size: u32,
    sc: u32,
    dfd: &[u8],
    kvd: &[u8],
    levels: &[Vec<u8>],
    uncomp: &[u64],
) -> Vec<u8> {
    let index_end = 80 + 24 * level_count;
    let dfd_off = if !dfd.is_empty() { index_end } else { 0 };
    let kvd_off = if !kvd.is_empty() { dfd_off + dfd.len() } else { 0 };
    let data_off = index_end + dfd.len() + kvd.len();
    let mut out = Vec::new();
    out.extend_from_slice(&[0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]);
    push_u32(&mut out, vk);
    push_u32(&mut out, type_size);
    push_u32(&mut out, w);
    push_u32(&mut out, h);
    push_u32(&mut out, 0);
    push_u32(&mut out, 0);
    push_u32(&mut out, 1);
    push_u32(&mut out, level_count as u32);
    push_u32(&mut out, sc);
    push_u32(&mut out, dfd_off as u32);
    push_u32(&mut out, dfd.len() as u32);
    push_u32(&mut out, kvd_off as u32);
    push_u32(&mut out, kvd.len() as u32);
    push_u64(&mut out, 0);
    push_u64(&mut out, 0);
    let mut off = data_off;
    for lv in 0..level_count {
        push_u64(&mut out, off as u64);
        push_u64(&mut out, levels[lv].len() as u64);
        push_u64(&mut out, uncomp[lv]);
        off += levels[lv].len();
    }
    out.extend_from_slice(dfd);
    out.extend_from_slice(kvd);
    for lv in 0..level_count {
        out.extend_from_slice(&levels[lv]);
    }
    out
}

fn mip_levels(w: u32, h: u32, level_count: usize, bw: usize, bh: usize) -> (Vec<Vec<u8>>, Vec<u64>) {
    let mut levels = Vec::new();
    let mut sizes = Vec::new();
    for lv in 0..level_count {
        let (dw, dh) = mips::mip_dimensions(w, h, lv);
        let n = block_len(bw, bh, dw as usize, dh as usize);
        sizes.push(n as u64);
        levels.push(payload(lv, n));
    }
    (levels, sizes)
}

fn run(name: &str, file: &[u8], has_max: bool, max_px: u32, limits: ImageLimits) -> String {
    let alive = || true;
    let max = if has_max { Some(max_px) } else { None };
    match ktx2::decode_bytes_with_limits(file, max, limits, &alive) {
        Some(Ok(d)) => {
            let mut out = format!(
                "case {name} ok w={} h={} mips={} srgb={} premult={}\n",
                d.size[0],
                d.size[1],
                d.levels.len(),
                if d.srgb { 1 } else { 0 },
                if d.premultiplied { 1 } else { 0 }
            );
            for (lv, bytes) in d.levels.iter().enumerate() {
                out += &format!("  level {lv} bytes={} fnv={}\n", bytes.len(), hex64(fnv(bytes)));
            }
            out
        }
        Some(Err(e)) => format!("case {name} err ImageError({:?})\n", e.0),
        None => format!("case {name} cancelled\n"),
    }
}

fn lim() -> ImageLimits {
    ImageLimits {
        max_side_v: MAX_SIDE,
        max_pixels_v: MAX_PIXELS,
        max_alloc_v: MAX_ALLOC,
        max_source_side_v: None,
        max_source_pixels_v: None,
        mips_v: true,
    }
}

struct Rng(u64);

impl Rng {
    fn draw(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn below(&mut self, n: u64) -> u64 {
        self.draw() % n
    }
}

const GEN_CASES: usize = 1000;
const VK_BLOCKS: [(u32, usize, usize); 8] = [
    (145, 4, 4),
    (146, 4, 4),
    (157, 4, 4),
    (158, 4, 4),
    (159, 5, 4),
    (160, 5, 4),
    (173, 10, 5),
    (184, 12, 12),
];

fn zstd_frame(n: usize, rle: bool, level: usize, magic_ok: bool) -> Vec<u8> {
    let mut out = Vec::new();
    if magic_ok {
        out.extend_from_slice(&[0x28, 0xB5, 0x2F, 0xFD]);
    } else {
        out.extend_from_slice(&[1, 2, 3, 4]);
    }
    out.push(0xA0);
    push_u32(&mut out, n as u32);
    let hdr = ((n << 3) | ((if rle { 1 } else { 0 }) << 1) | 1) as u32;
    out.extend_from_slice(&hdr.to_le_bytes()[..3]);
    if rle {
        out.push(payload(level, 1)[0]);
    } else {
        out.extend_from_slice(&payload(level, n));
    }
    out
}

fn gen_case(i: usize, rng: &mut Rng) -> String {
    let (vk, bw, bh) = if rng.below(20) == 0 {
        (rng.below(100) as u32, 4usize, 4usize)
    } else {
        VK_BLOCKS[rng.below(8) as usize]
    };
    let w = 1 + rng.below(40) as u32;
    let h = 1 + rng.below(40) as u32;
    let full_chain = {
        let mut s = w.max(h) as usize;
        let mut c = 1usize;
        while s > 1 {
            s /= 2;
            c += 1;
        }
        c
    };
    let level_count = (1 + rng.below(6) as usize).min(full_chain);
    let type_size = if rng.below(24) == 0 { 2 } else { 1 };
    let zstd = rng.below(4) == 0;
    let sc = if zstd { 2 } else { 0 };
    let transfer = match rng.below(20) {
        0..=9 => 2,
        10..=18 => 1,
        _ => 5,
    };
    let primaries = if rng.below(2) == 0 { 1 } else { 10 };
    let flags = rng.below(2) as u32;
    let dfd = if rng.below(25) == 0 { Vec::new() } else { make_dfd(transfer, primaries, flags) };
    let kvd = match rng.below(32) {
        0..=15 => Vec::new(),
        16..=23 => kv_entry(&joined("KTXorientation", "rd"), 0),
        24..=27 => kv_entry(&joined("KTXwriter", "rune"), 0),
        28 => {
            let mut v = kv_entry(&joined("KTXorientation", "rd"), 0);
            v.extend_from_slice(&kv_entry(&joined("KTXwriter", "rune"), 0));
            v
        }
        29 => kv_entry(&joined("KTXorientation", "ld"), 0),
        30 => kv_entry(&[97, 98, 99], 0),
        _ => kv_entry(&[97, 0, 118], 0x55),
    };
    let mut levels: Vec<Vec<u8>> = Vec::new();
    let mut uncomp: Vec<u64> = Vec::new();
    for lv in 0..level_count {
        let (dw, dh) = mips::mip_dimensions(w, h, lv);
        let n = block_len(bw, bh, dw as usize, dh as usize);
        let rle = rng.below(2) == 0;
        let magic_ok = rng.below(12) != 0;
        let mismatch = rng.below(64);
        let u = match mismatch {
            0 => n + 1,
            1 => n - 1,
            _ => n,
        };
        if zstd {
            levels.push(zstd_frame(n, rle, lv, magic_ok));
        } else {
            levels.push(payload(lv, n));
        }
        uncomp.push(u as u64);
    }
    let mut file = build(vk, w, h, level_count, type_size, sc, &dfd, &kvd, &levels, &uncomp);
    if rng.below(16) == 0 {
        let cut = 1 + rng.below(8) as usize;
        file.truncate(file.len() - cut);
    }
    let has_max = rng.below(3) == 0;
    let max_px = [16u32, 64, 256, 1024][rng.below(4) as usize];
    let mut l = lim();
    if rng.below(8) == 0 {
        l.mips_v = false;
    }
    if rng.below(20) == 0 {
        l.max_pixels_v = 10 + rng.below(200);
    }
    run(&format!("gen_{i:04}"), &file, has_max, max_px, l)
}

fn main() {
    let dfd_srgb = make_dfd(2, 1, 0);
    let bc7_raw = payload(0, 16);
    let kvd_rd = kv_entry(&joined("KTXorientation", "rd"), 0);
    let mut out = String::new();
    let l = lim();

    let f = build(145, 4, 4, 1, 1, 0, &dfd_srgb, &[], &[bc7_raw.clone()], &[16]);
    out += &run("bc7_linear_1x_raw", &f, false, 0, l);

    let f2 = build(146, 4, 4, 1, 1, 0, &dfd_srgb, &kvd_rd, &[bc7_raw.clone()], &[16]);
    out += &run("bc7_srgb_with_orientation_kvd", &f2, false, 0, l);

    let (lv3, sz3) = mip_levels(20, 12, 3, 4, 4);
    let f3 = build(157, 20, 12, 3, 1, 0, &dfd_srgb, &[], &lv3, &sz3);
    out += &run("astc4x4_linear_3_levels", &f3, false, 0, l);

    let (lv7, sz7) = mip_levels(64, 48, 7, 4, 4);
    let f4 = build(158, 64, 48, 7, 1, 0, &dfd_srgb, &[], &lv7, &sz7);
    out += &run("astc4x4_srgb_pick_start_20", &f4, true, 20, l);
    out += &run("astc4x4_srgb_pick_start_16", &f4, true, 16, l);
    out += &run("astc4x4_srgb_all_levels", &f4, false, 0, l);

    let mut lim_nomips = l;
    lim_nomips.mips_v = false;
    out += &run("astc4x4_srgb_no_mips_pick_20", &f4, true, 20, lim_nomips);

    let dfd_p3 = make_dfd(1, 10, 1);
    let f5 = build(146, 4, 4, 1, 1, 0, &dfd_p3, &[], &[bc7_raw.clone()], &[16]);
    out += &run("bc7_dfd_linear_displayp3_premult", &f5, false, 0, l);

    let mut zraw: Vec<u8> = vec![0x28, 0xB5, 0x2F, 0xFD, 0x20, 16, 0x81, 0x00, 0x00];
    zraw.extend_from_slice(&payload(0, 16));
    let f6 = build(145, 4, 4, 1, 1, 2, &dfd_srgb, &[], &[zraw.clone()], &[16]);
    out += &run("bc7_zstd_raw_block", &f6, false, 0, l);

    let zrle: Vec<u8> = vec![0x28, 0xB5, 0x2F, 0xFD, 0x20, 16, 0x83, 0x00, 0x00, 0x7F];
    let f7 = build(145, 4, 4, 1, 1, 2, &dfd_srgb, &[], &[zrle.clone()], &[16]);
    out += &run("bc7_zstd_rle_block", &f7, false, 0, l);

    let zbad: Vec<u8> = vec![1, 2, 3, 4];
    let f8 = build(145, 4, 4, 1, 1, 2, &dfd_srgb, &[], &[zbad.clone()], &[16]);
    out += &run("bc7_zstd_bad_frame", &f8, false, 0, l);

    let f9 = build(100, 4, 4, 1, 1, 0, &dfd_srgb, &[], &[bc7_raw.clone()], &[16]);
    out += &run("err_unsupported_vkformat", &f9, false, 0, l);

    let f10 = build(146, 4, 4, 1, 2, 0, &dfd_srgb, &[], &[bc7_raw.clone()], &[16]);
    out += &run("err_type_size", &f10, false, 0, l);

    let f11 = build(146, 4, 4, 1, 1, 0, &make_dfd(5, 1, 0), &[], &[bc7_raw.clone()], &[16]);
    out += &run("err_dfd_transfer", &f11, false, 0, l);

    let kvd_ld = kv_entry(&joined("KTXorientation", "ld"), 0);
    let f12 = build(146, 4, 4, 1, 1, 0, &dfd_srgb, &kvd_ld, &[bc7_raw.clone()], &[16]);
    out += &run("err_kvd_orientation", &f12, false, 0, l);

    let kvd_nonul = kv_entry(&[97, 98, 99], 0);
    let f13 = build(146, 4, 4, 1, 1, 0, &dfd_srgb, &kvd_nonul, &[bc7_raw.clone()], &[16]);
    out += &run("err_kvd_missing_nul", &f13, false, 0, l);

    let kvd_pad = kv_entry(&[97, 0, 118], 0x55);
    let f14 = build(146, 4, 4, 1, 1, 0, &dfd_srgb, &kvd_pad, &[bc7_raw.clone()], &[16]);
    out += &run("err_kvd_nonzero_padding", &f14, false, 0, l);

    let kvd_unaligned: Vec<u8> = vec![1, 0, 0, 0, 0, 0];
    let f15 = build(146, 4, 4, 1, 1, 0, &dfd_srgb, &kvd_unaligned, &[bc7_raw.clone()], &[16]);
    out += &run("err_kvd_unaligned", &f15, false, 0, l);

    let f16 = build(145, 4, 4, 1, 1, 0, &dfd_srgb, &[], &[bc7_raw.clone()], &[15]);
    out += &run("err_uncompressed_length", &f16, false, 0, l);

    let f17 = build(145, 4, 4, 1, 1, 0, &dfd_srgb, &[], &[bc7_raw.clone()], &[16]);
    out += &run("err_truncated_level", &f17[..f17.len() - 4], false, 0, l);
    out += &run("err_truncated_header", &f17[..79], false, 0, l);

    let f18 = build(145, 0, 4, 1, 1, 0, &dfd_srgb, &[], &[Vec::new()], &[0]);
    out += &run("err_zero_width", &f18, false, 0, l);

    let mut lim_pixels = l;
    lim_pixels.max_pixels_v = 10;
    out += &run("err_pixel_budget", &f, false, 0, lim_pixels);

    let f19 = build(145, 4, 4, 1, 1, 0, &[], &[], &[bc7_raw.clone()], &[16]);
    out += &run("err_missing_dfd", &f19, false, 0, l);

    out += &run("err_truncated_level_index", &f3[..80 + 24], false, 0, l);

    let mut grng = Rng(0x5EED_CAFE_0001);
    for i in 0..GEN_CASES {
        out += &gen_case(i, &mut grng);
    }

    print!("{out}");
}
