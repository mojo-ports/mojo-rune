// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/aac_imdct/aac_imdct_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/aac_imdct/rust/Cargo.toml
//
// Includes upstream aac/imdct.rs by path. `AacError`, `alloc_zeroed` and `reserve_exact` are stand-ins
// for the crate's items in aac/mod.rs (same names, same behaviour); imdct.rs names them through `super::`.
#![allow(dead_code)]
extern crate alloc;
extern crate std;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/aac/imdct.rs"]
mod imdct;

use alloc::vec::Vec;
use imdct::Imdct;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AacError {
    InvalidData,
    OutOfMemory,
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

fn main() {
    for n in [16usize, 64, 256, 2048] {
        let mut plan = match Imdct::build(n) {
            Ok(p) => p,
            Err(e) => {
                println!("build {} err {:?}", n, e);
                continue;
            }
        };
        println!("build {} ok", n);
        let n2 = n / 2;
        let spec: Vec<f32> = (0..n2)
            .map(|i| ((i * 37) % 101) as f32 / 101.0f32 - 0.5f32)
            .collect();
        let scale = 1.0f64 / (n as f64);
        let mut out = alloc::vec![0.0f32; n];
        plan.transform(&spec, &mut out, scale);
        for (i, v) in out.iter().enumerate() {
            println!("n{} {} {}", n, i, v.to_bits());
        }
        // Scale 1 with a second block of the same plan: scratch from the first call must not leak.
        let spec2: Vec<f32> = (0..n2).map(|i| if i % 3 == 0 { 1.0f32 } else { -0.25f32 }).collect();
        let mut out2 = alloc::vec![0.0f32; n];
        plan.transform(&spec2, &mut out2, 1.0f64);
        for (i, v) in out2.iter().enumerate() {
            println!("m{} {} {}", n, i, v.to_bits());
        }
    }
    println!("build 8192 {}", match Imdct::build(8192) { Ok(_) => "ok".to_string(), Err(e) => alloc::format!("err {:?}", e) });
    println!("build 12 {}", match Imdct::build(12) { Ok(_) => "ok".to_string(), Err(e) => alloc::format!("err {:?}", e) });
}
