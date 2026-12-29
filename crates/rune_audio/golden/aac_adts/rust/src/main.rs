// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/aac_adts/aac_adts_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/aac_adts/rust/Cargo.toml
//
// Includes upstream aac/adts.rs and aac/codebooks.rs by path (adts uses `super::AacError` and
// `super::codebooks::SAMPLE_RATES`). The stand-ins below mirror golden/aac_codebooks/rust/src/main.rs.
#![allow(dead_code)]
extern crate alloc;
extern crate std;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/imdct.rs"]
mod imdct;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/codebooks.rs"]
mod codebooks;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/adts.rs"]
mod adts;

use adts::{AdtsFrameIter, AdtsHeader, find_adts_sync};
use alloc::vec::Vec;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AacError {
    InvalidData,
    OutOfMemory,
    UnexpectedEof,
    InvalidSync,
    InvalidHeader,
}

pub struct BitReader<'a> {
    _p: core::marker::PhantomData<&'a ()>,
}

impl<'a> BitReader<'a> {
    pub fn read_bit(&mut self) -> Result<bool, AacError> {
        Err(AacError::InvalidData)
    }
}

#[inline]
pub fn reserve_exact<T>(buf: &mut Vec<T>, additional: usize) -> Result<(), AacError> {
    if additional == 0 {
        return Ok(());
    }
    buf.try_reserve_exact(additional)
        .map_err(|_| AacError::OutOfMemory)
}

#[inline]
pub fn alloc_zeroed<T: Copy>(len: usize, value: T) -> Result<Vec<T>, AacError> {
    let mut buf = Vec::new();
    reserve_exact(&mut buf, len)?;
    buf.resize(len, value);
    Ok(buf)
}

struct Lcg(u64);

impl Lcg {
    fn draw(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) & 0x7fff_ffff;
        self.0
    }
}

fn gen_input(rng: &mut Lcg) -> Vec<u8> {
    let big = rng.draw() % 4 == 0;
    let length = (rng.draw() % (if big { 400 } else { 40 })) as usize;
    let mut d: Vec<u8> = Vec::new();
    for _ in 0..length {
        d.push((rng.draw() % 256) as u8);
    }
    let mode = rng.draw() % 4;
    if mode >= 1 && length >= 7 {
        let mut p = (rng.draw() % ((length - 6) as u64)) as usize;
        if mode == 1 {
            p = 0;
        }
        let r1 = rng.draw();
        let mut b1 = 0xf0 | (r1 & 0x0f);
        if (r1 >> 4) % 4 != 0 {
            b1 &= 0xf9;
        }
        let r2 = rng.draw();
        let sr = rng.draw() % 14;
        let b2 = (r2 & 0xc3) | (sr << 2);
        d[p] = 0xff;
        d[p + 1] = b1 as u8;
        d[p + 2] = b2 as u8;
        d[p + 3] = 0;
        d[p + 4] = (rng.draw() % 64) as u8;
        d[p + 5] = (rng.draw() % 256) as u8;
        d[p + 6] = (rng.draw() % 256) as u8;
    }
    d
}

fn main() {
    let mut rng = Lcg(12345);
    for i in 0..2000 {
        let d = gen_input(&mut rng);
        println!("in {} len {}", i, d.len());
        match AdtsHeader::parse(&d) {
            Ok(h) => {
                let ch: i64 = match h.channels() {
                    Some(c) => c as i64,
                    None => -1,
                };
                println!(
                    "ok {} {} {} {} {} {} {} {} {} {} {}",
                    h.mpeg2 as u8,
                    h.has_crc as u8,
                    h.object_type,
                    h.sample_rate,
                    h.channel_config,
                    h.frame_len,
                    h.header_len,
                    h.buffer_fullness,
                    h.raw_data_blocks,
                    h.payload_len(),
                    ch
                );
            }
            Err(e) => println!("err {:?}", e),
        }
        let s: i64 = match find_adts_sync(&d) {
            Some(v) => v as i64,
            None => -1,
        };
        println!("sync {}", s);
        let mut n = 0;
        for f in AdtsFrameIter::new(&d) {
            let sum: u64 = f.payload.iter().map(|&b| b as u64).sum();
            println!(
                "frame {} {} {} {} {}",
                f.offset,
                f.header.frame_len,
                f.header.header_len,
                f.payload.len(),
                sum
            );
            n += 1;
        }
        println!("frames {}", n);
    }
}
