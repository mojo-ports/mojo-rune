// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/mp3_header/mp3_header_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
//     --manifest-path crates/rune_audio/golden/mp3_header/rust/Cargo.toml > <scratch>/hdr_rust.txt
// `parse_frame_header` and its tables are copied verbatim from src/mp3/header.rs (step 153.7);
// the enums and FrameHeader are the same shapes, without the rest of the crate.
#![allow(dead_code)]

const SYNC_MASK: u32 = 0xFFE0_0000;
const HEADER_LEN: usize = 4;

const BITRATES_MPEG1_L3: [u32; 15] = [
    0, 32_000, 40_000, 48_000, 56_000, 64_000, 80_000, 96_000, 112_000, 128_000, 160_000, 192_000,
    224_000, 256_000, 320_000,
];

const BITRATES_MPEG2_L3: [u32; 15] = [
    0, 8_000, 16_000, 24_000, 32_000, 40_000, 48_000, 56_000, 64_000, 80_000, 96_000, 112_000,
    128_000, 144_000, 160_000,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum MpegVersion {
    Mpeg1,
    Mpeg2,
    Mpeg2p5,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ChannelMode {
    Stereo,
    JointStereo { mid_side: bool, intensity: bool },
    DualChannel,
    Mono,
}

impl ChannelMode {
    fn count(self) -> u16 {
        match self {
            Self::Mono => 1,
            Self::Stereo | Self::JointStereo { .. } | Self::DualChannel => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mp3Error {
    InvalidHeader,
    UnsupportedFormat,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct FrameHeader {
    version: MpegVersion,
    bitrate: u32,
    sample_rate: u32,
    sample_rate_idx: usize,
    channel_mode: ChannelMode,
    has_crc: bool,
    frame_len: usize,
}

impl FrameHeader {
    fn crc_len(self) -> usize {
        if self.has_crc { 2 } else { 0 }
    }

    fn side_info_len(self) -> usize {
        let mono = self.channel_mode.count() == 1;
        match self.version {
            MpegVersion::Mpeg1 => {
                if mono { 17 } else { 32 }
            }
            _ => {
                if mono { 9 } else { 17 }
            }
        }
    }
}

fn parse_frame_header(word: u32) -> Result<FrameHeader, Mp3Error> {
    if (word & SYNC_MASK) != SYNC_MASK {
        return Err(Mp3Error::InvalidHeader);
    }

    let version = match (word >> 19) & 0x3 {
        0b00 => MpegVersion::Mpeg2p5,
        0b10 => MpegVersion::Mpeg2,
        0b11 => MpegVersion::Mpeg1,
        _ => return Err(Mp3Error::InvalidHeader),
    };

    let layer_bits = (word >> 17) & 0x3;
    if layer_bits == 0b00 {
        return Err(Mp3Error::InvalidHeader);
    }

    let br_idx = ((word >> 12) & 0xF) as usize;
    let sr_bits = (word >> 10) & 0x3;
    if br_idx == 15 || sr_bits == 3 {
        return Err(Mp3Error::InvalidHeader);
    }
    if layer_bits != 0b01 || br_idx == 0 {
        return Err(Mp3Error::UnsupportedFormat);
    }

    let has_crc = (word & 0x0001_0000) == 0;
    let bitrate = match version {
        MpegVersion::Mpeg1 => BITRATES_MPEG1_L3[br_idx],
        MpegVersion::Mpeg2 | MpegVersion::Mpeg2p5 => BITRATES_MPEG2_L3[br_idx],
    };

    let (sample_rate, sample_rate_idx) = match (version, sr_bits) {
        (MpegVersion::Mpeg1, 0) => (44_100, 0),
        (MpegVersion::Mpeg1, 1) => (48_000, 1),
        (MpegVersion::Mpeg1, _) => (32_000, 2),
        (MpegVersion::Mpeg2, 0) => (22_050, 3),
        (MpegVersion::Mpeg2, 1) => (24_000, 4),
        (MpegVersion::Mpeg2, _) => (16_000, 5),
        (MpegVersion::Mpeg2p5, 0) => (11_025, 6),
        (MpegVersion::Mpeg2p5, 1) => (12_000, 7),
        (MpegVersion::Mpeg2p5, _) => (8_000, 8),
    };

    let has_padding = (word & 0x0200) != 0;
    let channel_mode = match (word >> 6) & 0x3 {
        0b00 => ChannelMode::Stereo,
        0b01 => ChannelMode::JointStereo {
            mid_side: (word & 0x20) != 0,
            intensity: (word & 0x10) != 0,
        },
        0b10 => ChannelMode::DualChannel,
        _ => ChannelMode::Mono,
    };

    let factor: u32 = match version {
        MpegVersion::Mpeg1 => 144,
        MpegVersion::Mpeg2 | MpegVersion::Mpeg2p5 => 72,
    };
    let frame_len = ((factor * bitrate) / sample_rate) as usize + usize::from(has_padding);
    let hdr = FrameHeader {
        version,
        bitrate,
        sample_rate,
        sample_rate_idx,
        channel_mode,
        has_crc,
        frame_len,
    };
    if frame_len < HEADER_LEN + hdr.crc_len() + hdr.side_info_len() {
        return Err(Mp3Error::InvalidHeader);
    }
    Ok(hdr)
}

fn version_name(v: MpegVersion) -> &'static str {
    match v {
        MpegVersion::Mpeg1 => "Mpeg1",
        MpegVersion::Mpeg2 => "Mpeg2",
        MpegVersion::Mpeg2p5 => "Mpeg2p5",
    }
}

fn mode_name(m: ChannelMode) -> String {
    match m {
        ChannelMode::Stereo => "Stereo 0 0".to_string(),
        ChannelMode::JointStereo { mid_side, intensity } => {
            format!("JointStereo {} {}", mid_side as u8, intensity as u8)
        }
        ChannelMode::DualChannel => "DualChannel 0 0".to_string(),
        ChannelMode::Mono => "Mono 0 0".to_string(),
    }
}

fn emit(word: u32) {
    match parse_frame_header(word) {
        Ok(h) => println!(
            "w={:08x} ok v={} br={} sr={} sri={} mode={} crc={} len={}",
            word,
            version_name(h.version),
            h.bitrate,
            h.sample_rate,
            h.sample_rate_idx,
            mode_name(h.channel_mode),
            h.has_crc as u8,
            h.frame_len
        ),
        Err(e) => println!("w={:08x} err {:?}", word, e),
    }
}

fn main() {
    // Every combination of the fields the parser reads (version, layer, protection, bitrate,
    // sample rate, padding, channel mode, mode extension), then a pseudo-random sweep.
    for ver in 0..4u32 {
        for layer in 0..4u32 {
            for prot in 0..2u32 {
                for br in 0..16u32 {
                    for sr in 0..4u32 {
                        for pad in 0..2u32 {
                            for mode in 0..4u32 {
                                for ext in 0..4u32 {
                                    let word = SYNC_MASK
                                        | (ver << 19)
                                        | (layer << 17)
                                        | ((1 - prot) << 16)
                                        | (br << 12)
                                        | (sr << 10)
                                        | (pad << 9)
                                        | (mode << 6)
                                        | (ext << 4);
                                    emit(word);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    for i in 0..20000u64 {
        let w = ((i * 2_654_435_761u64) as u32) ^ ((i as u32).wrapping_mul(0x9E37_79B9));
        emit(w);
        emit(w | SYNC_MASK);
    }
}
