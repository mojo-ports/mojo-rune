// Golden driver for the crate-root recorder re-exports (upstream lib.rs `pub use recorder::...`
// lines that name recorder items). Compiles upstream recorder/error.rs, format.rs and meter.rs
// unmodified (via #[path], the @UP@ placeholder is filled in by run.sh) and prints every
// observable value in a stable text format. Floats are printed as IEEE bit patterns so the two
// outputs compare exactly. Not covered: the audio, camera, screen, video and other modules of
// lib.rs, and native_surface (owned by the rune-media-surface port).
#![allow(dead_code, unused_imports)]

#[path = "@UP@/error.rs"]
mod recorder_error;
#[path = "@UP@/format.rs"]
mod format;
#[path = "@UP@/meter.rs"]
mod meter;

pub use format::{
    DEFAULT_RECORD_CHANNELS, DEFAULT_RECORD_SAMPLE_RATE, MAX_RECORD_CHANNELS, MAX_RECORD_SAMPLE_RATE,
    MIN_RECORD_SAMPLE_RATE, RecordFormat, RecorderConfig,
};
pub use meter::Level;
pub use recorder_error::RecorderError;
pub(crate) use meter::Meter;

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

fn bits(x: f32) -> u32 {
    x.to_bits()
}

fn kind(e: &RecorderError) -> u32 {
    match e {
        RecorderError::InvalidConfig(_) => 0,
        RecorderError::PermissionDenied(_) => 1,
        RecorderError::DeviceNotFound(_) => 2,
        RecorderError::DeviceLost(_) => 3,
        RecorderError::Io(_) => 4,
        RecorderError::Unsupported(_) => 5,
        RecorderError::Backend(_) => 6,
    }
}

fn main() {
    println!(
        "consts min={} max={} default={} channels={} max_channels={}",
        MIN_RECORD_SAMPLE_RATE, MAX_RECORD_SAMPLE_RATE, DEFAULT_RECORD_SAMPLE_RATE,
        DEFAULT_RECORD_CHANNELS, MAX_RECORD_CHANNELS
    );

    for f in [RecordFormat::Aac, RecordFormat::Wav, RecordFormat::OpusWebM] {
        println!("format ext={} mime={}", f.extension(), f.mime_type());
    }
    for p in ["a.wav", "a.WAV", "clip.webm", "clip.weba", "clip.m4a", "clip", "x.OPUS"] {
        let f = RecordFormat::from_path(std::path::Path::new(p));
        println!("from_path {p} -> {}", f.extension());
    }

    let cfgs = [
        RecorderConfig::new(RecordFormat::Wav),
        RecorderConfig::new(RecordFormat::Aac).sample_rate(7_999),
        RecorderConfig::new(RecordFormat::Aac).sample_rate(192_000).channels(2),
        RecorderConfig::new(RecordFormat::OpusWebM).channels(0),
        RecorderConfig::new(RecordFormat::OpusWebM).channels(3),
        RecorderConfig::new(RecordFormat::Wav).device_id("   "),
        RecorderConfig::new(RecordFormat::Wav).device_id("mic\u{0}1"),
        RecorderConfig::new(RecordFormat::Wav).device_id(" usb-mic "),
        RecorderConfig::new(RecordFormat::Wav).max_duration(std::time::Duration::ZERO),
    ];
    for (i, c) in cfgs.iter().enumerate() {
        match c.validate() {
            Ok(()) => println!("validate #{i} ok rate={} ch={}", c.sample_rate, c.channels),
            Err(m) => println!("validate #{i} err {m}"),
        }
    }

    for e in [
        RecorderError::InvalidConfig("bad".into()),
        RecorderError::PermissionDenied("no mic".into()),
        RecorderError::DeviceNotFound("gone".into()),
        RecorderError::DeviceLost("unplugged".into()),
        RecorderError::Io("disk full".into()),
        RecorderError::Unsupported("codec".into()),
        RecorderError::Backend("init".into()),
    ] {
        println!("error kind={} msg={}", kind(&e), e);
    }

    let s = Level::SILENT;
    println!("silent peak={} rms={} meter={}", bits(s.peak_db()), bits(s.rms_db()), bits(s.meter()));

    let mut m = Meter::default();
    println!("meter0 level={} raw={}", bits(m.level().meter()), bits(m.raw_level().meter()));
    m.push_db(0.0, 0.0, 0.01);
    let r = m.raw_level();
    println!("push_db raw peak={} rms={} meter={}", bits(r.peak_db()), bits(r.rms_db()), bits(r.meter()));
    let l = m.level();
    println!("push_db level peak={} rms={} meter={}", bits(l.peak_db()), bits(l.rms_db()), bits(l.meter()));
    m.push_db(-6.0, -20.0, 0.05);
    let l = m.level();
    println!("push_db2 level peak={} rms={} meter={}", bits(l.peak_db()), bits(l.rms_db()), bits(l.meter()));
    m.push_samples([0.5f32, -0.25, 0.125, 0.0].into_iter(), 8_000);
    let r = m.raw_level();
    println!("samples raw peak={} rms={}", bits(r.peak_db()), bits(r.rms_db()));
}
