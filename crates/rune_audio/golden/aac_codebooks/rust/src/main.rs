// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/aac_codebooks/aac_codebooks_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/aac_codebooks/rust/Cargo.toml
//
// Includes upstream aac/codebooks.rs and aac/imdct.rs by path. `AacError`, `alloc_zeroed`, `reserve_exact`
// and `BitReader` are stand-ins for items in aac/mod.rs; `BitReader::read_bit` always fails because the
// golden does not exercise `decode_symbol`.
#![allow(dead_code)]
extern crate alloc;
extern crate std;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/imdct.rs"]
mod imdct;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/codebooks.rs"]
mod codebooks;

use alloc::vec::Vec;
use codebooks::{Codebooks, NUM_CODEBOOKS, SAMPLE_RATES, packed_table, subband_info};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AacError {
    InvalidData,
    OutOfMemory,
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

fn join(v: &[u16]) -> String {
    v.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(" ")
}

fn main() {
    for &r in SAMPLE_RATES.iter() {
        let info = subband_info(r);
        println!(
            "rate {} long {} short {} tns {} {}",
            r,
            join(info.long_bands),
            join(info.short_bands),
            info.tns_max_long,
            info.tns_max_short
        );
    }
    let cb = match Codebooks::build() {
        Ok(c) => {
            println!("build ok {}", NUM_CODEBOOKS);
            c
        }
        Err(e) => {
            println!("build err {:?}", e);
            return;
        }
    };
    for i in 0..NUM_CODEBOOKS {
        let t = packed_table(i);
        let sum: u64 = t.iter().map(|&e| e as u64).sum();
        println!("table {} len {} sum {}", i, t.len(), sum);
    }
    let mut qs: Vec<i32> = (-300..=300).collect();
    qs.extend([8191, 8192, 8200, 20000, -8191, -8192, -8200]);
    for q in qs {
        println!("dq {} {}", q, cb.dequant(q as i16).to_bits());
    }
    for i in 0..256usize {
        println!("ns {} {}", i, cb.normal_scale(i).to_bits());
    }
    for i in 0..256usize {
        println!("is {} {}", i, cb.intensity_scale(i).to_bits());
    }
}
