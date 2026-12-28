// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/vorbis_residue/vorbis_residue_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/vorbis_residue/rust/Cargo.toml
//
// Includes upstream vorbis/bits.rs, vorbis/codebook.rs and vorbis/residue.rs by path. `VorbisError`,
// `ByteBudget` and the two codebook limits are stand-ins copied from upstream vorbis/mod.rs (same
// variants, order and arithmetic); the included modules only name them through `super::`.
#![allow(dead_code)]
extern crate alloc;

use core::mem::size_of;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/bits.rs"]
mod bits;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/codebook.rs"]
mod codebook;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/residue.rs"]
mod residue;

use bits::BitReader;
use codebook::Codebook;
use residue::{inverse_couple, Residue, ResidueScratch};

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

pub const MAX_CODEBOOK_ENTRIES: usize = 65536;
pub const MAX_CODEBOOK_MULTIPLICANDS: usize = 262144;

struct ByteBudget {
    used: usize,
    max: usize,
    exceeded: bool,
    needed: Option<usize>,
}

impl ByteBudget {
    const fn new(max: usize) -> Self {
        Self { used: 0, max, exceeded: false, needed: None }
    }

    fn charge(&mut self, bytes: usize) -> Result<(), VorbisError> {
        let Some(next) = self.used.checked_add(bytes) else {
            self.exceeded = true;
            self.needed = None;
            return Err(VorbisError::LimitExceeded);
        };
        if next > self.max {
            self.exceeded = true;
            self.needed = Some(next);
            return Err(VorbisError::LimitExceeded);
        }
        self.used = next;
        Ok(())
    }

    fn charge_count<T>(&mut self, count: usize) -> Result<(), VorbisError> {
        let Some(bytes) = count.checked_mul(size_of::<T>()) else {
            self.exceeded = true;
            self.needed = None;
            return Err(VorbisError::LimitExceeded);
        };
        self.charge(bytes)
    }

    fn release(&mut self, bytes: usize) {
        self.used = self.used.saturating_sub(bytes);
    }
}

fn hex8(v: u32) -> String {
    format!("{:08x}", v)
}

fn pack_vorbis_f32(neg: bool, mant: u32, exp: u32) -> u32 {
    (u32::from(neg) << 31) | ((exp & 0x03ff) << 21) | (mant & 0x001f_ffff)
}

fn xorshift(state: &mut u64) -> u64 {
    let mut x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    x
}

#[derive(Default)]
struct LsbWriter {
    buf: Vec<u8>,
    cur: u8,
    used: u8,
}

impl LsbWriter {
    fn write(&mut self, val: u32, bits: u32) {
        for shift in 0..bits {
            if ((val >> shift) & 1) != 0 {
                self.cur |= 1u8 << self.used;
            }
            self.used += 1;
            if self.used == 8 {
                self.buf.push(self.cur);
                self.cur = 0;
                self.used = 0;
            }
        }
    }

    fn finish(mut self) -> Vec<u8> {
        if self.used > 0 {
            self.buf.push(self.cur);
        }
        self.buf
    }
}

fn write_vq_tail(
    bw: &mut LsbWriter,
    lookup_type: u32,
    min_raw: u32,
    delta_raw: u32,
    value_bits: u32,
    sequence_p: bool,
    mults: &[u32],
) {
    bw.write(lookup_type, 4);
    if lookup_type == 0 {
        return;
    }
    bw.write(min_raw, 32);
    bw.write(delta_raw, 32);
    bw.write(value_bits - 1, 4);
    bw.write(u32::from(sequence_p), 1);
    for &m in mults {
        bw.write(m, value_bits);
    }
}

fn encode_uniform(
    dims: u32,
    entries_exp: u32,
    lookup_type: u32,
    min_raw: u32,
    delta_raw: u32,
    value_bits: u32,
    sequence_p: bool,
    mults: &[u32],
) -> Vec<u8> {
    let entries = 1u32 << entries_exp;
    let mut bw = LsbWriter::default();
    bw.write(0x564342, 24);
    bw.write(dims, 16);
    bw.write(entries, 24);
    bw.write(1, 1); // ordered
    bw.write(entries_exp.max(1) - 1, 5);
    bw.write(entries, bits::ilog(entries as i32) as u32);
    write_vq_tail(&mut bw, lookup_type, min_raw, delta_raw, value_bits, sequence_p, mults);
    bw.finish()
}


fn parse_book(bytes: &[u8]) -> Result<Codebook, VorbisError> {
    let mut rem_e = MAX_CODEBOOK_ENTRIES;
    let mut rem_m = MAX_CODEBOOK_MULTIPLICANDS;
    let mut budget = ByteBudget::new(usize::MAX);
    let mut br = BitReader::new(bytes, 0);
    Codebook::parse(&mut br, &mut rem_e, &mut rem_m, &mut budget)
}

fn residue_setup(
    kind: u32,
    begin: u32,
    end: u32,
    psize_m1: u32,
    class_m1: u32,
    classbook: u32,
    cascades: &[u32],
    book_ids: &[u32],
) -> Vec<u8> {
    let mut bw = LsbWriter::default();
    bw.write(kind, 16);
    bw.write(begin, 24);
    bw.write(end, 24);
    bw.write(psize_m1, 24);
    bw.write(class_m1, 6);
    bw.write(classbook, 8);
    for &c in cascades {
        bw.write(c & 7, 3);
        if c >= 8 {
            bw.write(1, 1);
            bw.write(c >> 3, 5);
        } else {
            bw.write(0, 1);
        }
    }
    for &b in book_ids {
        bw.write(b, 8);
    }
    bw.finish()
}

fn hex_join(v: &[f32]) -> String {
    v.iter()
        .map(|x| format!("{:08x}", x.to_bits()))
        .collect::<Vec<_>>()
        .join(" ")
}

fn residue_case(out: &mut String, name: &str, setup: &[u8], books: &[Codebook], packet: &[u8]) {
    let mut br = BitReader::new(setup, 0);
    match Residue::parse(&mut br, books) {
        Err(e) => out.push_str(&format!("{} err {:?}\n", name, e)),
        Ok(res) => {
            out.push_str(&format!("{} parse ok\n", name));
            let mut spectrum = vec![0f32; 32];
            let mut scratch = ResidueScratch::default();
            let mut pr = BitReader::new(packet, 0);
            match res.decode(
                &mut pr,
                books,
                &[0, 1],
                &[false, false],
                16,
                16,
                &mut spectrum,
                &mut scratch,
            ) {
                Ok(()) => out.push_str(&format!("{} spec {}\n", name, hex_join(&spectrum))),
                Err(e) => out.push_str(&format!("{} decode err {:?}\n", name, e)),
            }
        }
    }
}

fn main() {
    let mut out = String::new();

    // Section A: inverse square-polar coupling over a pseudo-random spectrum.
    let mut st: u64 = 0x243F_6A88_85A3_08D3;
    let mut spec: Vec<f32> = (0..32)
        .map(|_| ((xorshift(&mut st) & 0xFFFF) as i64 - 32768) as f32 / 1024.0)
        .collect();
    inverse_couple(&[(0u8, 1u8), (2, 3)], 8, 8, &mut spec);
    out.push_str(&format!("couple {}\n", hex_join(&spec)));

    // Section B: residue headers and decode over three VQ-capable codebooks.
    let b0 = encode_uniform(2, 2, 0, 0, 0, 1, false, &[]);
    let b1_mults: Vec<u32> = (0..2).map(|_| (xorshift(&mut st) & 0xF) as u32).collect();
    let b1 = encode_uniform(
        2,
        3,
        1,
        pack_vorbis_f32(true, 13, 785),
        pack_vorbis_f32(false, 7, 784),
        4,
        false,
        &b1_mults,
    );
    let b2_mults: Vec<u32> = (0..16).map(|_| (xorshift(&mut st) & 0xF) as u32).collect();
    let b2 = encode_uniform(
        2,
        3,
        2,
        pack_vorbis_f32(false, 19301, 777),
        pack_vorbis_f32(true, 123457, 780),
        4,
        true,
        &b2_mults,
    );
    let books = vec![
        parse_book(&b0).unwrap(),
        parse_book(&b1).unwrap(),
        parse_book(&b2).unwrap(),
    ];

    let mut pst: u64 = 0x9E37_79B9_7F4A_7C15;
    let packet: Vec<u8> = (0..24).map(|_| (xorshift(&mut pst) & 0xFF) as u8).collect();

    let cascades = [1u32, 3];
    let ids = [1u32, 1, 2];
    for (name, kind) in [("f0", 0u32), ("f1", 1), ("f2", 2)] {
        let setup = residue_setup(kind, 0, 16, 3, 1, 0, &cascades, &ids);
        residue_case(&mut out, name, &setup, &books, &packet);
    }
    let bad_kind = residue_setup(3, 0, 16, 3, 1, 0, &cascades, &ids);
    residue_case(&mut out, "bad_kind", &bad_kind, &books, &packet);
    let bad_range = residue_setup(1, 10, 4, 3, 1, 0, &cascades, &ids);
    residue_case(&mut out, "bad_range", &bad_range, &books, &packet);
    let bad_book = residue_setup(1, 0, 16, 3, 1, 0, &cascades, &[7, 1, 2]);
    residue_case(&mut out, "bad_book", &bad_book, &books, &packet);

    print!("{}", out);
}
