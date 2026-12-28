// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/mp4_boxes/mp4_boxes_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_audio/golden/mp4_boxes/rust/Cargo.toml

use rune_audio::mp4::{probe_mp4, Mp4AudioReader, Mp4Codec};

const SILENCE: &str = "upstream/src/crates/rune/tests/fixtures/silence.m4a";
const RGBW: &str = "upstream/src/crates/rune/tests/fixtures/rgbw.mp4";

fn fourcc(v: [u8; 4]) -> String {
    format!("{:08x}", u32::from_be_bytes(v))
}

fn main() {
    let f = std::fs::read(SILENCE).expect("silence.m4a");
    let info = probe_mp4(&f).expect("probe");
    let (codec, len) = match info.codec {
        Mp4Codec::Aac { asc } => ("Aac".to_string(), asc.len()),
        Mp4Codec::Opus { dops } => ("Opus".to_string(), dops.len()),
        Mp4Codec::Flac { dfla } => ("Flac".to_string(), dfla.len()),
        Mp4Codec::Alac { magic } => ("Alac".to_string(), magic.len()),
        Mp4Codec::Other(c) => (format!("Other {}", fourcc(c)), 0),
    };
    let total = match info.trim.total_samples {
        Some(v) => v.to_string(),
        None => "none".to_string(),
    };
    let elst = match (info.trim.elst_media_time, info.trim.elst_segment_duration) {
        (Some(m), Some(s)) => format!("{m}/{s}"),
        _ => "none".to_string(),
    };
    println!(
        "info major={} mvts={} mvdur={} mts={} mdur={} codec={} len={} sr={} ch={} bits={} n={} delay={} pad={} total={} elst={}",
        fourcc(info.major_brand),
        info.movie_timescale,
        info.movie_duration,
        info.media_timescale,
        info.media_duration,
        codec,
        len,
        info.sample_rate,
        info.channels,
        info.sample_size,
        info.sample_count,
        info.trim.encoder_delay,
        info.trim.encoder_padding,
        total,
        elst
    );

    let mut r = Mp4AudioReader::new(&f).expect("reader");
    let mut i = 0usize;
    while let Some(s) = r.next_sample().expect("next_sample") {
        let lo = s.data.as_ptr() as usize - f.as_ptr() as usize;
        let hi = lo + s.data.len();
        println!("sample i={} lo={} hi={} dur={} pts={}", i, lo, hi, s.duration, s.pts);
        i += 1;
    }
    println!("end samples={}", i);

    let rgbw = std::fs::read(RGBW).expect("rgbw.mp4");
    match probe_mp4(&rgbw) {
        Err(e) => println!("rgbw probe_err {:?}", e),
        Ok(_) => println!("rgbw probe_ok"),
    }
    match Mp4AudioReader::new(&rgbw) {
        Err(e) => println!("rgbw reader_err {:?}", e),
        Ok(_) => println!("rgbw reader_ok"),
    }

    for cut in [1usize, 7, 15, 27, 35, 143, 432, 710, 881, 889, 897, 950, 1004] {
        match Mp4AudioReader::new(&f[..cut]) {
            Err(e) => println!("cut={} err {:?}", cut, e),
            Ok(_) => println!("cut={} ok", cut),
        }
    }
    let mut r890 = Mp4AudioReader::new(&f[..890]).expect("head only");
    match r890.next_sample() {
        Err(e) => println!("cut=890 first_next_err {:?}", e),
        Ok(_) => println!("cut=890 first_next_ok"),
    }
    match r890.next_sample() {
        Err(e) => println!("cut=890 second_next_err {:?}", e),
        Ok(None) => println!("cut=890 second_next_none"),
        Ok(Some(_)) => println!("cut=890 second_next_some"),
    }
}
