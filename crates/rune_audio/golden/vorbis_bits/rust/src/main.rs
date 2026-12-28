// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/vorbis_bits/vorbis_bits_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/vorbis_bits/rust/Cargo.toml
//
// Includes upstream vorbis/bits.rs by path. `VorbisError` is a stand-in for the crate's enum
// (same variants, same order); bits.rs only names it through `super::VorbisError`.
#![allow(dead_code)]
extern crate alloc;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/bits.rs"]
mod bits;

use bits::{advance_checked, checked_pow_le, float32_unpack, ilog, lookup1_values, read_u32_le, BitReader};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VorbisError {
    UnexpectedEof,
    InvalidSignature,
    InvalidHeader,
    InvalidCodebook,
    InvalidPacket,
    Unsupported,
    LimitExceeded,
    OutOfMemory,
}

fn make_data() -> Vec<u8> {
    (0..80u32).map(|i| ((i * 59 + 0xA3) & 0xFF) as u8).collect()
}

fn res(r: Result<u32, VorbisError>) -> String {
    match r {
        Ok(v) => v.to_string(),
        Err(e) => format!("err {:?}", e),
    }
}

fn bit(b: Option<bool>) -> String {
    match b {
        Some(v) => (v as u8).to_string(),
        None => "none".to_string(),
    }
}

fn main() {
    let data = make_data();

    // Section A: reservoir reads across widths, peek and the tail.
    let mut br = BitReader::new(&data, 3);
    println!("r33 {}", res(br.read_bits(33)));
    for w in 0..=32u32 {
        println!("r{} {}", w, res(br.read_bits(w)));
    }
    match br.peek_u10() {
        Some(v) => println!("peek10 {}", v),
        None => println!("peek10 none"),
    }
    println!("r10 {}", res(br.read_bits(10)));
    for i in 0..9 {
        println!("t{} {}", i, res(br.read_bits(8)));
    }
    println!("tail8 {}", res(br.read_bits(8)));
    println!("tailbit {}", bit(br.read_bit_or_eof()));
    println!("tail1 {}", res(br.read_bits(1)));

    // Section B: past the end of the slice.
    let mut past = BitReader::new(&data, 85);
    println!("past bit {}", bit(past.read_bit_or_eof()));
    println!("past r8 {}", res(past.read_bits(8)));

    // Section C: single bits from the start, then mixed widths.
    let mut bits1 = BitReader::new(&data, 0);
    let mut line = String::from("bits");
    for _ in 0..16 {
        line.push_str(&format!(" {}", bit(bits1.read_bit_or_eof())));
    }
    println!("{}", line);
    let mut mix = BitReader::new(&data, 0);
    println!("mix5 {}", res(mix.read_bits(5)));
    println!("mix0 {}", res(mix.read_bits(0)));
    println!("mix32 {}", res(mix.read_bits(32)));
    println!("mix3 {}", res(mix.read_bits(3)));

    // Section D: scalar helpers.
    for x in [-3i32, 0, 1, 2, 3, 4, 255, 256, i32::MAX] {
        println!("ilog {} {}", x, ilog(x));
    }
    for (e, d) in [(0u32, 2u32), (5, 0), (10, 1), (10, 2), (100, 3), (1000, 2), (81, 4), (3, 5), (1, 7)] {
        println!("lookup1 {} {} {}", e, d, lookup1_values(e, d));
    }
    let i64max = i64::MAX as u64;
    for (b, e, l) in [(2u64, 10u32, 1024u64), (2, 10, 1023), (1, 50, 1), (0, 3, 0), (3, 40, i64max)] {
        println!("pow {} {} {} {}", b, e, l, checked_pow_le(b, e, l));
    }

    // Section E: little-endian u32 and checked advance.
    for start in [0usize, 76, 77] {
        let mut p = start;
        match read_u32_le(&data, &mut p) {
            Ok(v) => println!("u32 {} {} pos {}", start, v, p),
            Err(e) => println!("u32 {} err {:?} pos {}", start, e, p),
        }
    }
    for (p, d, t) in [(0usize, 80usize, 80usize), (0, 81, 80), (5, 3, 8), (6, 3, 8)] {
        match advance_checked(p, d, t) {
            Ok(v) => println!("adv {} {} {} {}", p, d, t, v),
            Err(e) => println!("adv {} {} {} err {:?}", p, d, t, e),
        }
    }

    // Section F: custom float unpack, as IEEE bits.
    for v in [0u32, 1, 0x60a0_1234, 0xe0a0_0001, 0x4000_0000, 0x6000_0001, 0x7fff_ffff, 0x0010_0000, 0x8000_0000] {
        println!("f32 {:08x} {:08x}", v, float32_unpack(v).to_bits());
    }
}
