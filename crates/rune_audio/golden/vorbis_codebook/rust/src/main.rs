// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/vorbis_codebook/vorbis_codebook_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/vorbis_codebook/rust/Cargo.toml
//
// Includes upstream vorbis/bits.rs and vorbis/codebook.rs by path. `VorbisError`, `ByteBudget` and
// the two codebook limits are stand-ins copied from upstream vorbis/mod.rs (same variants, order
// and arithmetic); codebook.rs only names them through `super::`.
#![allow(dead_code)]
extern crate alloc;

use core::mem::size_of;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/bits.rs"]
mod bits;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/vorbis/codebook.rs"]
mod codebook;

use bits::{lookup1_values, float32_unpack, BitReader};
use codebook::{Codebook, HuffmanTree};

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

fn encode_unordered_scalar(lengths: &[u32]) -> Vec<u8> {
    let mut bw = LsbWriter::default();
    bw.write(0x564342, 24);
    bw.write(1, 16);
    bw.write(lengths.len() as u32, 24);
    bw.write(0, 1); // unordered
    bw.write(0, 1); // not sparse
    for &l in lengths {
        bw.write(l - 1, 5);
    }
    write_vq_tail(&mut bw, 0, 0, 0, 1, false, &[]);
    bw.finish()
}

fn encode_sparse(
    dims: u32,
    entries: u32,
    active: &[usize],
    lookup_type: u32,
    min_raw: u32,
    delta_raw: u32,
    value_bits: u32,
    sequence_p: bool,
    mults: &[u32],
) -> Vec<u8> {
    let mut bw = LsbWriter::default();
    bw.write(0x564342, 24);
    bw.write(dims, 16);
    bw.write(entries, 24);
    bw.write(0, 1); // unordered
    bw.write(1, 1); // sparse
    for idx in 0..(entries as usize) {
        if active.contains(&idx) {
            bw.write(1, 1);
            bw.write(1, 5); // length 2
        } else {
            bw.write(0, 1);
        }
    }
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

fn print_book(out: &mut String, n: usize, book: &Codebook, packet: &[u8], vq: bool) {
    out.push_str(&format!(
        "book {} dims {} entries {} has_vq {}\n",
        n,
        book.dimensions(),
        book.entries(),
        book.has_vq()
    ));
    let mut br = BitReader::new(packet, 0);
    for _ in 0..200 {
        match book.decode_scalar_or_eof(&mut br) {
            Ok(Some(s)) => out.push_str(&format!("sym {}\n", s)),
            Ok(None) => {
                out.push_str("sym none\n");
                break;
            }
            Err(e) => {
                out.push_str(&format!("sym err {:?}\n", e));
                break;
            }
        }
    }
    if !vq {
        return;
    }
    let mut br = BitReader::new(packet, 0);
    let dims = book.dimensions();
    for _ in 0..40 {
        let mut dst = [0.0f32; 8];
        match book.decode_vq_add(&mut br, &mut dst, dims, 2) {
            Ok(true) => {
                let s: Vec<String> = dst.iter().map(|v| hex8(v.to_bits())).collect();
                out.push_str(&format!("vq {}\n", s.join(" ")));
            }
            Ok(false) => {
                out.push_str("vq none\n");
                break;
            }
            Err(e) => {
                out.push_str(&format!("vq err {:?}\n", e));
                break;
            }
        }
    }
}

fn main() {
    let mut out = String::new();

    // Section A: Huffman trie from lengths (deep tree and single-symbol tree).
    let data: Vec<u8> = vec![
        0x00, 0x80, 0x00, 0xFF, 0x55, 0xAA, 0x01, 0x00, 0x00, 0x00, 0x80, 0x7F, 0x3C, 0xC3, 0x0F,
        0xF0, 0x12,
    ];
    let tree = HuffmanTree::from_lengths(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 16])
        .unwrap();
    let mut br = BitReader::new(&data, 0);
    for _ in 0..200 {
        match tree.decode_or_eof(&mut br) {
            Ok(Some(s)) => out.push_str(&format!("huff {}\n", s)),
            Ok(None) => {
                out.push_str("huff none\n");
                break;
            }
            Err(e) => {
                out.push_str(&format!("huff err {:?}\n", e));
                break;
            }
        }
    }
    let single = HuffmanTree::from_lengths(&[0, 0, 1, 0]).unwrap();
    let mut rs = BitReader::new(&[0x5A, 0xC3], 0);
    for _ in 0..17 {
        match single.decode_or_eof(&mut rs) {
            Ok(Some(s)) => out.push_str(&format!("single {}\n", s)),
            Ok(None) => out.push_str("single none\n"),
            Err(e) => out.push_str(&format!("single err {:?}\n", e)),
        }
    }

    // Section B: codebooks parsed from encoded setup bytes, decoded on a fixed packet.
    let mut st: u64 = 0x9E37_79B9_7F4A_7C15;
    let packet: Vec<u8> = vec![0x3A, 0xC5, 0x00, 0xFF, 0x91, 0x0E, 0x77, 0x2B, 0xE4, 0x18];

    let b1 = encode_unordered_scalar(&[1, 2, 3, 4, 4]);
    let book = parse_book(&b1).unwrap();
    print_book(&mut out, 1, &book, &packet, false);

    let b2 = encode_uniform(1, 3, 0, 0, 0, 1, false, &[]);
    let book = parse_book(&b2).unwrap();
    print_book(&mut out, 2, &book, &packet, false);

    let mults_d1: Vec<u32> = (0..2).map(|_| (xorshift(&mut st) & 0x3FF) as u32).collect();
    let b3 = encode_uniform(4, 4, 1, pack_vorbis_f32(true, 13, 785), pack_vorbis_f32(false, 7, 784), 10, true, &mults_d1);
    let book = parse_book(&b3).unwrap();
    print_book(&mut out, 3, &book, &packet, true);

    let lv2 = 64usize;
    let mults_d2: Vec<u32> = (0..lv2).map(|_| (xorshift(&mut st) & 0x3FF) as u32).collect();
    let b4 = encode_uniform(4, 4, 2, pack_vorbis_f32(false, 19301, 777), pack_vorbis_f32(true, 123457, 780), 10, false, &mults_d2);
    let book = parse_book(&b4).unwrap();
    print_book(&mut out, 4, &book, &packet, true);

    let mults_i: Vec<u32> = vec![11, 42, 7, 199, 3];
    let b5 = encode_sparse(5, 3277, &[0, 13, 1024, 3276], 1, pack_vorbis_f32(true, 17, 783), pack_vorbis_f32(false, 29, 781), 8, true, &mults_i);
    let book = parse_book(&b5).unwrap();
    print_book(&mut out, 5, &book, &packet, true);

    let mults_e: Vec<u32> = (0..16385).map(|i| (i & 1) as u32).collect();
    let b6 = encode_sparse(5, 3277, &[0, 13, 1024, 3276], 2, pack_vorbis_f32(true, 17, 783), pack_vorbis_f32(false, 29, 781), 1, false, &mults_e);
    let book = parse_book(&b6).unwrap();
    print_book(&mut out, 6, &book, &packet, true);

    let _ = lookup1_values(16, 4);
    let _ = float32_unpack(0);
    print!("{}", out);
}
