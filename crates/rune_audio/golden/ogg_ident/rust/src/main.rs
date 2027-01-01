// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/ogg_ident/ogg_ident_golden.mojo for the Ogg BOS identification
// parsers (`rune_audio.ogg.ident`), part 153.11. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
//       --manifest-path crates/rune_audio/golden/ogg_ident/rust/Cargo.toml
#![allow(dead_code)]
extern crate alloc;
extern crate std;

mod error;

// Stand-in for crate::flac (see src/flac.rs); only parse_stream_info and FlacStreamInfo are used.
mod flac;

mod ogg;

use alloc::vec::Vec;
use error::DecodeLimits;
use ogg::ident::{
    OggCodec, identify_packet, parse_opus_head, parse_vorbis_head, probe_ogg_with_limits,
};

struct Lcg(u64);

impl Lcg {
    fn draw(&mut self) -> u64 {
        self.0 = (self.0.wrapping_mul(1103515245).wrapping_add(12345)) & 0x7FFF_FFFF;
        self.0
    }
}

fn codec_name(c: OggCodec) -> &'static str {
    match c {
        OggCodec::Opus => "Opus",
        OggCodec::Vorbis => "Vorbis",
        OggCodec::Flac => "Flac",
        OggCodec::Unknown => "Unknown",
    }
}

fn opus_packet(ch: u8, fam: u8, table: &[u8]) -> Vec<u8> {
    let mut h = Vec::new();
    h.extend_from_slice(b"OpusHead");
    h.push(1);
    h.push(ch);
    h.extend_from_slice(&[0, 0, 0x80, 0xBB, 0, 0, 0, 0]);
    h.push(fam);
    h.extend_from_slice(table);
    h
}

fn vorbis_packet(ch: u8, rate: u32, bs: u8) -> Vec<u8> {
    let mut h = Vec::new();
    h.push(1);
    h.extend_from_slice(b"vorbis");
    h.extend_from_slice(&0u32.to_le_bytes());
    h.push(ch);
    h.extend_from_slice(&rate.to_le_bytes());
    h.extend_from_slice(&0i32.to_le_bytes());
    h.extend_from_slice(&128000i32.to_le_bytes());
    h.extend_from_slice(&0i32.to_le_bytes());
    h.push(bs);
    h.push(1);
    h
}

fn flac_packet(rate: u32, ch: u8, bps: u8) -> Vec<u8> {
    let mut h = Vec::new();
    h.extend_from_slice(b"\x7fFLAC");
    h.extend_from_slice(&[1, 0]);
    h.extend_from_slice(&1u16.to_be_bytes());
    h.extend_from_slice(b"fLaC");
    h.push(0);
    h.extend_from_slice(&[0, 0, 34]);
    h.extend_from_slice(&16u16.to_be_bytes());
    h.extend_from_slice(&4096u16.to_be_bytes());
    h.extend_from_slice(&[0; 6]);
    let packed: u64 = ((rate as u64) & 0xF_FFFF) << 44
        | (((ch - 1) as u64) & 0x07) << 41
        | (((bps - 1) as u64) & 0x1F) << 36
        | 48000u64;
    h.extend_from_slice(&packed.to_be_bytes());
    h.extend_from_slice(&[0; 16]);
    h
}

fn page(htype: u8, serial: u32, seq: u32, packet: &[u8]) -> Vec<u8> {
    let mut p = Vec::new();
    p.extend_from_slice(b"OggS");
    p.push(0);
    p.push(htype);
    p.extend_from_slice(&0u64.to_le_bytes());
    p.extend_from_slice(&serial.to_le_bytes());
    p.extend_from_slice(&seq.to_le_bytes());
    p.extend_from_slice(&[0, 0, 0, 0]);
    p.push(1);
    p.push(packet.len() as u8);
    p.extend_from_slice(packet);
    let crc = ogg::crc32(&p);
    p[22..26].copy_from_slice(&crc.to_le_bytes());
    p
}

fn stream(packets: &[(u32, Vec<u8>)]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut seen: Vec<u32> = Vec::new();
    for (i, (serial, pkt)) in packets.iter().enumerate() {
        let bos = if seen.contains(serial) { 0 } else { 2 };
        seen.push(*serial);
        out.extend_from_slice(&page(bos, *serial, i as u32, pkt));
    }
    out
}

fn print_probe(label: &str, bytes: &[u8]) {
    let limits = DecodeLimits::default();
    match probe_ogg_with_limits(bytes, &limits) {
        Ok(info) => {
            let mut line = std::format!(
                "probe {} ok serial={} codec={} rate={} ch={} bps={}",
                label,
                info.serial,
                codec_name(info.codec),
                info.sample_rate.map_or(-1i64, |v| v as i64),
                info.channels.map_or(-1i64, |v| v as i64),
                info.bits_per_sample.map_or(-1i64, |v| v as i64)
            );
            if let Some(h) = &info.opus {
                line += &std::format!(
                    " opus={},{},{},{},{},{}",
                    h.version,
                    h.channels,
                    h.pre_skip,
                    h.input_sample_rate,
                    h.output_gain,
                    h.channel_mapping_family
                );
            }
            if let Some(h) = &info.vorbis {
                line += &std::format!(
                    " vorbis={},{},{},{},{},{},{}",
                    h.channels,
                    h.sample_rate,
                    h.bitrate_maximum,
                    h.bitrate_nominal,
                    h.bitrate_minimum,
                    h.blocksize_0,
                    h.blocksize_1
                );
            }
            if let Some(f) = &info.flac {
                line += &std::format!(
                    " flac={},{},{},{},{}",
                    f.min_block_size,
                    f.max_block_size,
                    f.sample_rate,
                    f.channels,
                    f.bits_per_sample
                );
            }
            println!("{}", line);
        }
        Err(e) => println!("probe {} err {:?}", label, e),
    }
}

fn gen_opus(rng: &mut Lcg) -> Vec<u8> {
    let ch = (rng.draw() % 10) as u8;
    let fam = [0u8, 1, 2, 255][(rng.draw() % 4) as usize];
    let mut table = Vec::new();
    if fam != 0 {
        let streams = (rng.draw() % 4) as u8;
        let coupled = (rng.draw() % 4) as u8;
        table.push(streams);
        table.push(coupled);
        for _ in 0..ch {
            table.push((rng.draw() % 9) as u8);
        }
    }
    let mut p = opus_packet(ch, fam, &table);
    if rng.draw() % 3 == 0 && !p.is_empty() {
        let i = (rng.draw() as usize) % p.len();
        p[i] = (rng.draw() % 256) as u8;
    }
    if rng.draw() % 5 == 0 && !p.is_empty() {
        let n = (rng.draw() as usize) % p.len();
        p.truncate(n);
    }
    if rng.draw() % 7 == 0 {
        p[8] = (rng.draw() % 256) as u8;
    }
    p
}

fn gen_vorbis(rng: &mut Lcg) -> Vec<u8> {
    let ch = (rng.draw() % 4) as u8;
    let rate = [44100u32, 0, 48000, 8000][(rng.draw() % 4) as usize];
    let bs = (rng.draw() % 16) as u8;
    let mut p = vorbis_packet(ch, rate, bs);
    if rng.draw() % 3 == 0 {
        let i = (rng.draw() as usize) % p.len();
        p[i] = (rng.draw() % 256) as u8;
    }
    if rng.draw() % 6 == 0 {
        let n = (rng.draw() as usize) % p.len();
        p.truncate(n);
    }
    p
}

fn main() {
    let mut rng = Lcg(2024);
    for i in 0..60 {
        let p = gen_opus(&mut rng);
        let codec = codec_name(identify_packet(&p));
        match parse_opus_head(&p) {
            Ok(h) => println!(
                "opus {} {} ok {},{},{},{},{},{}",
                i,
                codec,
                h.version,
                h.channels,
                h.pre_skip,
                h.input_sample_rate,
                h.output_gain,
                h.channel_mapping_family
            ),
            Err(e) => println!("opus {} {} err {:?}", i, codec, e),
        }
    }
    for i in 0..40 {
        let p = gen_vorbis(&mut rng);
        let codec = codec_name(identify_packet(&p));
        match parse_vorbis_head(&p) {
            Ok(h) => println!(
                "vorbis {} {} ok {},{},{},{},{},{},{}",
                i,
                codec,
                h.channels,
                h.sample_rate,
                h.bitrate_maximum,
                h.bitrate_nominal,
                h.bitrate_minimum,
                h.blocksize_0,
                h.blocksize_1
            ),
            Err(e) => println!("vorbis {} {} err {:?}", i, codec, e),
        }
    }

    let opus = opus_packet(2, 0, &[]);
    let opus_fam1 = opus_packet(2, 1, &[1, 0, 0, 255]);
    let vorbis = vorbis_packet(2, 44100, 0xB8);
    let flac = flac_packet(96000, 2, 24);
    let unknown = b"\x00junk".to_vec();

    print_probe("opus_first", &stream(&[(1, opus.clone()), (2, vorbis.clone())]));
    print_probe("vorbis_first", &stream(&[(2, vorbis.clone()), (1, opus.clone())]));
    print_probe("unknown_then_opus", &stream(&[(3, unknown.clone()), (4, opus_fam1.clone())]));
    print_probe("unknown_only", &stream(&[(5, unknown.clone())]));
    print_probe("flac_only", &stream(&[(6, flac.clone())]));
    print_probe("empty", &[]);
    print_probe("bad_opus_family", &stream(&[(7, opus_packet(2, 1, &[5, 0, 9, 9]))]));
    print_probe("non_bos_first", &{
        let mut b = stream(&[(8, opus.clone())]);
        b[5] = 0;
        let crc = ogg::crc32(&{
            let mut z = b.clone();
            z[22..26].copy_from_slice(&[0, 0, 0, 0]);
            z
        });
        b[22..26].copy_from_slice(&crc.to_le_bytes());
        b
    });
    let mut rng2 = Lcg(77);
    for i in 0..30 {
        let a = gen_opus(&mut rng2);
        let b = gen_vorbis(&mut rng2);
        let bytes = stream(&[(10 + i as u32, a), (20 + i as u32, b)]);
        print_probe(&std::format!("mixed_{}", i), &bytes);
    }
}
