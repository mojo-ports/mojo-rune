// Golden driver: compiles upstream rune-media-av recorder/container.rs and recorder/error.rs
// unmodified (via #[path], the @UP@ placeholder is filled in by run.sh) and prints every
// observable value in a stable text format. Diff the output against the Mojo golden.
// Not covered: resample_interleaved (upstream #[cfg(test)] only) and OPUS_FRAME_SAMPLES (cfg-gated
// to linux and windows, so it is absent on macOS).
#![allow(dead_code, unused_imports)]

#[path = "@UP@/container.rs"]
mod container;
#[path = "@UP@/error.rs"]
mod recorder_error;

pub use recorder_error::RecorderError;

// Stub of the one rune_core call in container.rs (atomic rename of a staged file).
extern crate self as rune_core;

pub mod fs {
    pub fn rename_replace(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
        std::fs::rename(from, to)
    }
}

// Stub of the one upstream type error.rs names (crate::audio::AudioInputError), same variants.
mod audio {
    #[derive(Debug)]
    pub enum AudioInputError {
        InvalidConfig(String),
        DeviceNotFound(String),
        PermissionDenied(String),
        Unsupported,
        OpenFailed(String),
    }
}

use container::{
    AudioSink, OPUS_DEFAULT_PRE_SKIP, OPUS_SAMPLE_RATE, WavFileWriter, WebmFileWriter,
    encode_vint, encode_vint_fixed_8, f32_to_i16, opus_head, wav_header,
};

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn main() {
    println!("consts rate={} pre_skip={}", OPUS_SAMPLE_RATE, OPUS_DEFAULT_PRE_SKIP);

    for (sr, ch, data) in [(48_000u32, 1u16, 0u32), (44_100, 2, 1000), (8_000, 0, 5), (192_000, 2, u32::MAX)] {
        println!("wav_header sr={sr} ch={ch} data={data} {}", hex(&wav_header(sr, ch, data)));
    }

    let samples = [
        0.0f32, 0.5, -0.5, 1.0, -1.0, 2.0, -2.0, 0.25, f32::NAN, f32::INFINITY, f32::NEG_INFINITY,
        0.99999, -0.99999, 0.000015258789, 0.00001, -0.00001, 0.5 / 32767.0, 1.5 / 32767.0, 0.75,
    ];
    for (i, s) in samples.iter().enumerate() {
        println!("f32_to_i16 #{i} = {}", f32_to_i16(*s));
    }

    for (ch, sr, pre) in [(2u8, 48_000u32, 312u16), (1, 44_100, 0), (255, 8_000, 65_535)] {
        println!("opus_head ch={ch} sr={sr} pre={pre} {}", hex(&opus_head(ch, sr, pre)));
    }

    for v in [0u64, 1, 126, 127, 128, 300, 16_382, 16_383, 16_384, 1 << 32, (1u64 << 56) - 2] {
        println!("encode_vint {v} {}", hex(&encode_vint(v)));
    }
    for v in [0u64, 1, 1000, (1u64 << 56) - 2, (1u64 << 56) - 1] {
        println!("encode_vint_fixed_8 {v} {}", hex(&encode_vint_fixed_8(v)));
    }

    // WAV in memory: deterministic PCM (no transcendental functions, so the Mojo port matches).
    let mut w = WavFileWriter::create_memory(48_000, 2);
    let mut block = Vec::new();
    for i in 0..1000u32 {
        block.push((((i * 37) % 201) as f32 - 100.0) / 100.0 * 1.3);
    }
    for _ in 0..40 {
        w.write_pcm(&block).unwrap();
    }
    w.write_pcm(&block[..17]).unwrap();
    w.write_pcm(&[]).unwrap();
    let wav = w.finalize().unwrap().unwrap();
    println!("wav len={}", wav.len());
    for (k, chunk) in wav.chunks(64).enumerate() {
        println!("wav {:04} {}", k * 64, hex(chunk));
    }

    // WebM/EBML in memory: packets across two 5 s clusters.
    let mut m = WebmFileWriter::create_memory(48_000, 2, 312).unwrap();
    for i in 0..8u64 {
        let mut pkt = vec![0xFCu8, i as u8];
        pkt.extend((0..(40 + i as usize)).map(|j| (j as u8).wrapping_mul(3).wrapping_add(i as u8)));
        m.write_packet(i * 1250, &pkt).unwrap();
    }
    let webm = m.finalize(10_000.0).unwrap().unwrap();
    println!("webm len={}", webm.len());
    for (k, chunk) in webm.chunks(64).enumerate() {
        println!("webm {:04} {}", k * 64, hex(chunk));
    }
}
