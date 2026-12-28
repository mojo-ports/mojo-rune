// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/opus/opus_range_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/opus/rust/Cargo.toml
//
// Includes upstream opus/range.rs and opus/toc.rs by path. The enums and the `samples_48k`
// table are copied from upstream opus/mod.rs, because toc.rs names them through `super::`.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-audio/src/opus/range.rs"]
mod range;

#[path = "../../../../../../upstream/src/crates/rune-audio/src/opus/toc.rs"]
mod toc;

use range::RangeDecoder;
use toc::{OpusPacket, Toc};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum OpusMode {
    Silk,
    Hybrid,
    Celt,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum OpusBandwidth {
    Narrowband = 0,
    Mediumband = 1,
    Wideband = 2,
    SuperWideband = 3,
    Fullband = 4,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum OpusFrameSize {
    Ms2_5 = 0,
    Ms5 = 1,
    Ms10 = 2,
    Ms20 = 3,
    Ms40 = 4,
    Ms60 = 5,
}

impl OpusFrameSize {
    pub const fn samples_48k(self) -> u16 {
        [120, 240, 480, 960, 1_920, 2_880][self as usize]
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum OpusError {
    EmptyPacket,
    TruncatedPacket,
    InvalidFrameCount,
    InvalidFrameLength,
    FrameTooLarge,
    PacketTooLong,
}

fn mode_num(m: OpusMode) -> u8 {
    match m {
        OpusMode::Silk => 0,
        OpusMode::Hybrid => 1,
        OpusMode::Celt => 2,
    }
}

fn make_data() -> Vec<u8> {
    (0..96u32).map(|i| ((i * 91 + 7) & 0xFF) as u8).collect()
}

fn toc_lines(out: &mut String) {
    for b in 0..256u32 {
        let t = Toc::parse(b as u8);
        out.push_str(&format!(
            "toc b={} config={} mode={} bw={} fs={} ch={} pack={} to_byte={}\n",
            b,
            t.config,
            mode_num(t.mode),
            t.bandwidth as u8,
            t.frame_size as u8,
            t.channels(),
            t.packing.code(),
            t.to_byte()
        ));
    }
}

fn packets() -> Vec<Vec<u8>> {
    let long300: Vec<u8> = (0..300u32).map(|i| i as u8).collect();
    let mut p252 = vec![0x02u8, 252, 0];
    p252.extend_from_slice(&long300);
    let mut big = vec![0x00u8];
    big.extend((0..1276u32).map(|i| i as u8));
    vec![
        vec![0x00, 1, 2, 3],
        vec![0x01, 1, 2, 3, 4],
        vec![0x01, 1, 2, 3],
        vec![0x02, 2, 9, 9, 8, 8, 8],
        vec![0x02, 5, 1, 2],
        vec![0x03],
        vec![0x03, 0x00, 1, 2],
        vec![0x03, 0x02, 1, 2, 3, 4],
        vec![0x03, 0x42, 0x02, 10, 11, 12, 13, 14, 15, 0xAA, 0xBB],
        vec![0x03, 0x41, 0xFF, 3, 1, 2, 3, 4, 5, 9, 9, 9],
        vec![0x03, 0x43, 0x00, 1, 2, 3, 4, 5, 6],
        vec![0x03, 0x42, 0x02, 0, 0, 0, 0],
        vec![0xF8, 0x07, 1, 2, 3, 4, 5, 6, 7],
        vec![0x00],
        vec![],
        big,
        p252,
        vec![0x83, 0x03, 1, 2, 3, 4, 5, 6],
        vec![0x03, 0xC2, 0x02, 1, 2, 3, 4],
    ]
}

fn packet_lines(out: &mut String) {
    for (i, pkt) in packets().iter().enumerate() {
        match OpusPacket::parse(pkt) {
            Err(e) => out.push_str(&format!("pkt {} err {:?}\n", i, e)),
            Ok(p) => {
                let base = pkt.as_ptr() as usize;
                let frames: Vec<String> = p
                    .frames()
                    .iter()
                    .map(|f| format!("{}:{}", f.as_ptr() as usize - base, f.len()))
                    .collect();
                let padlen = p.padding.len();
                let padoff = if padlen > 0 { p.padding.as_ptr() as usize - base } else { 0 };
                out.push_str(&format!(
                    "pkt {} ok config={} vbr={} pad={} padlen={} padoff={} n={} samples={} frames={}\n",
                    i,
                    p.toc.config,
                    p.is_vbr as u8,
                    p.has_padding as u8,
                    padlen,
                    padoff,
                    p.frame_count(),
                    p.total_samples_48k(),
                    frames.join(",")
                ));
            }
        }
    }
}

fn state(dec: &RangeDecoder) -> String {
    format!(
        "range={} val={} tell={} tell_frac={} err={}",
        dec.range(),
        dec.val(),
        dec.tell(),
        dec.tell_frac(),
        dec.error() as u8
    )
}

fn range_lines(out: &mut String) {
    let buf = make_data();
    let mut dec = RangeDecoder::new(&buf);
    out.push_str(&format!("init storage={} {}\n", dec.storage(), state(&dec)));
    for k in 0..160u32 {
        let line = match k % 7 {
            0 => {
                let ft = 2 + (k * 37) % 1000;
                let s = dec.decode(ft);
                dec.update(s, s + 1, ft);
                format!("k={} decode ft={} s={}", k, ft, s)
            }
            1 => {
                let bits = 1 + k % 15;
                let s = dec.decode_bin(bits);
                dec.update(s, s + 1, 1 << bits);
                format!("k={} decode_bin bits={} s={}", k, bits, s)
            }
            2 => {
                let logp = 1 + k % 12;
                let r = dec.dec_bit_logp(logp);
                format!("k={} bit_logp logp={} r={}", k, logp, r)
            }
            3 => {
                let icdf: [u8; 5] = [200, 120, 60, 20, 0];
                let r = dec.dec_icdf(&icdf, 8);
                format!("k={} icdf r={}", k, r)
            }
            4 => {
                let ft = 2 + (k * 7919) % 100_000;
                let r = dec.dec_uint(ft);
                format!("k={} uint ft={} r={}", k, ft, r)
            }
            5 => {
                let bits = 1 + (k * 3) % 30;
                let r = dec.dec_bits(bits);
                format!("k={} bits n={} r={}", k, bits, r)
            }
            _ => {
                let fs = 4000 + k * 57;
                let decay = 8000 + k * 31;
                let r = dec.dec_laplace(fs, decay);
                format!("k={} laplace fs={} decay={} r={}", k, fs, decay, r)
            }
        };
        out.push_str(&format!("{} {}\n", line, state(&dec)));
    }
    let short = &buf[..3];
    let mut tail = RangeDecoder::new(short);
    out.push_str(&format!("tail storage={} {}\n", tail.storage(), state(&tail)));
    let a = tail.dec_bits(20);
    out.push_str(&format!("tail bits20 r={} {}\n", a, state(&tail)));
    let b = tail.dec_uint(1000);
    out.push_str(&format!("tail uint1000 r={} {}\n", b, state(&tail)));
    let c = tail.decode(0);
    out.push_str(&format!("tail decode0 r={} {}\n", c, state(&tail)));
    let d = tail.dec_bit_logp(0);
    out.push_str(&format!("tail logp0 r={} {}\n", d, state(&tail)));
    let e = tail.dec_icdf(&[], 8);
    out.push_str(&format!("tail icdf_empty r={} {}\n", e, state(&tail)));
}

fn main() {
    let mut out = String::new();
    toc_lines(&mut out);
    packet_lines(&mut out);
    range_lines(&mut out);
    print!("{}", out);
}
