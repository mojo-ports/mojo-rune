// Golden driver: compiles upstream audio/types.rs, audio/buffer.rs, audio/input/error.rs and
// audio/input/ring.rs unmodified (via #[path]) and prints results so the Mojo port can be diffed.
// f32 values are printed as raw bit patterns; byte buffers as hex.
// Not covered: audio/coreaudio_hal.rs (CoreAudio FFI, listeners, catch_unwind; platform part).
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/input/error.rs"]
mod error;
#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/input/ring.rs"]
mod ring;
#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/types.rs"]
mod types;
#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/buffer.rs"]
mod buffer;

// Stand-in for crate::clock::AudioPosition (lives in rune-media-surface, not ported here).
mod clock {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct AudioPosition;
}

use std::time::Duration;
use types::{AudioPushError, SampleFormat};

fn bits(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn bits_list(xs: &[f32]) -> String {
    xs.iter().map(|x| bits(*x)).collect::<Vec<_>>().join(" ")
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect::<Vec<_>>().join("")
}

fn main() {
    // error.rs: Display and lifecycle state
    let errs = [
        error::AudioInputError::InvalidConfig("bad rate".into()),
        error::AudioInputError::DeviceNotFound("mic0".into()),
        error::AudioInputError::PermissionDenied("denied".into()),
        error::AudioInputError::Unsupported,
        error::AudioInputError::OpenFailed("busy".into()),
    ];
    for e in &errs {
        println!("input_err {e}");
    }
    for s in [
        error::AudioInputState::Running,
        error::AudioInputState::Stopped,
        error::AudioInputState::DeviceLost("unplugged".into()),
    ] {
        match s {
            error::AudioInputState::Running => println!("input_state running"),
            error::AudioInputState::Stopped => println!("input_state stopped"),
            error::AudioInputState::DeviceLost(m) => println!("input_state device_lost {m}"),
        }
    }

    // types.rs: sample format width and output/push error Display
    for f in [SampleFormat::I16, SampleFormat::F32] {
        println!("fmt bytes={}", f.bytes_per_sample());
    }
    for e in [
        types::AudioOutputError::InvalidSpec("zero rate".into()),
        types::AudioOutputError::DeviceNotFound("spk".into()),
        types::AudioOutputError::Unsupported,
        types::AudioOutputError::OpenFailed("nope".into()),
    ] {
        println!("out_err {e}");
    }
    for e in [
        AudioPushError::Full,
        AudioPushError::Draining,
        AudioPushError::DeviceLost,
        AudioPushError::FormatMismatch,
        AudioPushError::Unaligned,
        AudioPushError::PullMode,
    ] {
        println!("push_err {e}");
    }

    // ring.rs: construction clamping
    for (req, ch) in [(0usize, 1u16), (5, 2), (24000, 2), (7, 3), (2_000_000, 1), (10, 0), (1, 4)] {
        let r = ring::SampleRing::new(req, ch);
        println!("ring_new req={req} ch={ch} cap={} len={} dropped={}", r.capacity(), r.len(), r.dropped());
    }

    // ring.rs: drop-oldest pushes and reads (2 channels, capacity 12)
    let mut r = ring::SampleRing::new(12, 2);
    let a: Vec<f32> = (0..8).map(|i| i as f32 * 0.25).collect();
    let d = r.push_drop_oldest(&a);
    println!("push a dropped={d} len={} total={}", r.len(), r.dropped());
    let d = r.push_drop_oldest(&[9.0, 10.0, 11.0, 12.0, 13.0, 14.0]);
    println!("push b dropped={d} len={} total={}", r.len(), r.dropped());
    let mut dst = vec![0f32; 5];
    let n = r.try_read(&mut dst);
    println!("read n={n} {}", bits_list(&dst[..n]));
    let d = r.push_drop_oldest(&[1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0]);
    println!("push c dropped={d} len={} total={}", r.len(), r.dropped());
    let d = r.push_drop_oldest(&[0.5]);
    println!("push odd dropped={d} len={} total={}", r.len(), r.dropped());
    let d = r.push_drop_oldest(&[0.5, 0.75, 1.0]);
    println!("push trailing dropped={d} len={} total={}", r.len(), r.dropped());
    let t = r.record_dropped(7);
    println!("record_dropped total={t}");
    let mut dst2 = vec![0f32; 64];
    let n = r.try_read(&mut dst2);
    println!("read2 n={n} {}", bits_list(&dst2[..n]));
    let n = r.try_read(&mut dst2);
    println!("read3 n={n}");
    r.clear();
    println!("cleared len={} cap={}", r.len(), r.capacity());

    // ring.rs: level helpers
    let rms_cases: Vec<Vec<f32>> = vec![
        vec![],
        vec![0.5, -0.5],
        vec![f32::NAN, 1.0, f32::INFINITY],
        vec![2.0, -3.0],
        vec![0.1, 0.2, 0.3, 0.4],
    ];
    for c in &rms_cases {
        let (rms, peak) = ring::chunk_rms_peak(c);
        println!("rms_peak {} {}", bits(rms), bits(peak));
    }

    // ring.rs: little-endian decode with a trailing partial sample
    let mut bytes = Vec::new();
    bytes.extend_from_slice(&1.5f32.to_le_bytes());
    bytes.extend_from_slice(&[1u8, 2, 3]);
    bytes.extend_from_slice(&(-0.25f32).to_le_bytes());
    bytes.extend_from_slice(&0x7fc0_0000u32.to_le_bytes());
    let mut out = vec![9.0f32];
    ring::decode_f32_le_into(&bytes, &mut out);
    println!("decode {}", bits_list(&out));

    // buffer.rs: capacity and quantum helpers
    for (sr, fb, ms) in [
        (48_000u32, 8usize, 2_500u64),
        (48_000, 8, 50),
        (48_000, 8, 20_000),
        (8_000, 2, 100),
        (44_100, 0, 2_500),
        (1_000_000, 4, 10_000),
    ] {
        let f = buffer::bounded_capacity_frames(sr, fb, Duration::from_millis(ms));
        println!("bounded sr={sr} fb={fb} ms={ms} frames={f}");
    }
    for sr in [0u32, 8_000, 44_100, 48_000, 96_000, 1_000_000] {
        println!("quantum sr={sr} frames={}", buffer::quantum_frames(sr));
    }

    // buffer.rs: PcmBuffer push, queue state and error results
    let mut pb = buffer::PcmBuffer::new(SampleFormat::F32, 48_000, 2, 8);
    println!("pcm new queued={} free={} free_bytes={} empty={}", pb.queued_frames(), pb.free_frames(), pb.free_bytes(), pb.is_empty());
    let ok = pb.push_f32(&[0.5, -0.5, 0.25, -0.25, 1.0, -1.0]);
    println!("push_f32 {:?} queued={} free={}", ok, pb.queued_frames(), pb.free_frames());
    println!("push_f32 odd {:?}", pb.push_f32(&[0.5, 0.5, 0.5]));
    println!("push_i16 mismatch {:?}", pb.push_i16(&[1, 2]));
    println!("push_f32 empty {:?}", pb.push_f32(&[]));
    println!("push_f32 fill {:?} queued={} free={}", pb.push_f32(&[0.1; 20]), pb.queued_frames(), pb.free_frames());
    println!("push_f32 full {:?}", pb.push_f32(&[0.1, 0.1]));
    let mut out_b = vec![0u8; 16];
    let got = pb.peek_scaled(3, 0.5, false, &mut out_b);
    println!("peek half n={got} bytes={}", hex(&out_b[..got * 8]));
    let got = pb.peek_scaled(2, 1.0, true, &mut out_b);
    println!("peek muted n={got} bytes={}", hex(&out_b[..got * 8]));
    pb.commit_read(2);
    println!("commit queued={} free={}", pb.queued_frames(), pb.free_frames());
    let rw = pb.rewind_tail(1);
    println!("rewind n={rw} queued={} free={}", pb.queued_frames(), pb.free_frames());
    let got = pb.peek_scaled(8, 1.0, false, &mut out_b);
    println!("peek after rewind n={got} bytes={}", hex(&out_b[..got * 8]));
    pb.clear();
    println!("clear queued={} empty={}", pb.queued_frames(), pb.is_empty());

    let mut pi = buffer::PcmBuffer::new(SampleFormat::I16, 48_000, 1, 4);
    println!("pcm i16 push {:?}", pi.push_i16(&[100, -200, 32767]));
    println!("pcm i16 f32 mismatch {:?}", pi.push_f32(&[0.5]));
    println!("pcm i16 bytes unaligned {:?}", pi.push_bytes(&[1, 2, 3]));
    println!("pcm i16 bytes {:?}", pi.push_bytes(&[1, 0, 2, 0]));
    let mut out_i = vec![0u8; 8];
    let got = pi.peek_scaled(8, 0.5, false, &mut out_i);
    println!("i16 peek n={got} bytes={}", hex(&out_i[..got * 2]));
    let e = buffer::PcmBuffer::empty(SampleFormat::I16, 2);
    println!("empty queued={} free={} free_bytes={}", e.queued_frames(), e.free_frames(), e.free_bytes());

    // buffer.rs: gain on raw bytes
    let mut g16: Vec<u8> = [1000i16, -1000, 32767, -32768].iter().flat_map(|s| s.to_le_bytes()).collect();
    buffer::apply_gain_in_place(SampleFormat::I16, &mut g16, 0.333, false);
    println!("gain i16 0.333 {}", hex(&g16));
    let mut g16b: Vec<u8> = [1000i16, -1000].iter().flat_map(|s| s.to_le_bytes()).collect();
    buffer::apply_gain_in_place(SampleFormat::I16, &mut g16b, 1.0, true);
    println!("gain i16 muted {}", hex(&g16b));
    let mut gf: Vec<u8> = [0.75f32, f32::NAN, -2.0].iter().flat_map(|s| s.to_le_bytes()).collect();
    buffer::apply_gain_in_place(SampleFormat::F32, &mut gf, 0.5, false);
    println!("gain f32 0.5 {}", hex(&gf));
    let mut gf2: Vec<u8> = [0.75f32, 1.0].iter().flat_map(|s| s.to_le_bytes()).collect();
    buffer::apply_gain_in_place(SampleFormat::F32, &mut gf2, f32::INFINITY, false);
    println!("gain f32 inf {}", hex(&gf2));
    let mut gf3: Vec<u8> = [0.75f32].iter().flat_map(|s| s.to_le_bytes()).collect();
    buffer::apply_gain_in_place(SampleFormat::F32, &mut gf3, 1.0, false);
    println!("gain f32 unity {}", hex(&gf3));
}
