# Golden driver for the crate-root recorder re-exports: prints the same lines as golden/lib/main.rs
# (upstream recorder/error.rs, format.rs and meter.rs compiled by rustc). Imports go through the
# crate root (rune_media_av.lib), so this also checks the re-export surface. Diff the two (run.sh).
from std.memory import bitcast

from rune_media_av.lib import (
    DEFAULT_RECORD_CHANNELS,
    DEFAULT_RECORD_SAMPLE_RATE,
    FLOOR_DB,
    Level,
    MAX_RECORD_CHANNELS,
    MAX_RECORD_SAMPLE_RATE,
    MIN_RECORD_SAMPLE_RATE,
    Meter,
    RecordFormat,
    RecorderConfig,
    RecorderError,
)


def bits(x: Float32) -> String:
    return String(Int(bitcast[DType.uint32](x)))


def show_config(i: Int, c: RecorderConfig) raises:
    try:
        c.validate()
        print(
            "validate #" + String(i) + " ok rate=" + String(Int(c.sample_rate)) + " ch=" + String(Int(c.channels))
        )
    except e:
        print("validate #" + String(i) + " err " + String(e))


def show_level(label: String, l: Level):
    print(
        label + " peak=" + bits(l.peak_db()) + " rms=" + bits(l.rms_db()) + " meter=" + bits(l.meter())
    )


def main() raises:
    print(
        "consts min=" + String(Int(MIN_RECORD_SAMPLE_RATE)) + " max=" + String(Int(MAX_RECORD_SAMPLE_RATE))
        + " default=" + String(Int(DEFAULT_RECORD_SAMPLE_RATE)) + " channels=" + String(Int(DEFAULT_RECORD_CHANNELS))
        + " max_channels=" + String(Int(MAX_RECORD_CHANNELS))
    )

    var formats = List[RecordFormat]()
    formats.append(RecordFormat.aac())
    formats.append(RecordFormat.wav())
    formats.append(RecordFormat.opus_webm())
    for f in formats:
        print("format ext=" + f.extension() + " mime=" + f.mime_type())

    var paths = List[String]()
    paths.append("a.wav")
    paths.append("a.WAV")
    paths.append("clip.webm")
    paths.append("clip.weba")
    paths.append("clip.m4a")
    paths.append("clip")
    paths.append("x.OPUS")
    for p in paths:
        print("from_path " + p + " -> " + RecordFormat.from_path(p).extension())

    var cfgs = List[RecorderConfig]()
    cfgs.append(RecorderConfig.new(RecordFormat.wav()))
    cfgs.append(RecorderConfig.new(RecordFormat.aac()).with_sample_rate(7999))
    cfgs.append(RecorderConfig.new(RecordFormat.aac()).with_sample_rate(192000).with_channels(2))
    cfgs.append(RecorderConfig.new(RecordFormat.opus_webm()).with_channels(0))
    cfgs.append(RecorderConfig.new(RecordFormat.opus_webm()).with_channels(3))
    cfgs.append(RecorderConfig.new(RecordFormat.wav()).with_device_id("   "))
    cfgs.append(RecorderConfig.new(RecordFormat.wav()).with_device_id("mic\x001"))
    cfgs.append(RecorderConfig.new(RecordFormat.wav()).with_device_id(" usb-mic "))
    cfgs.append(RecorderConfig.new(RecordFormat.wav()).with_max_duration(UInt64(0), UInt32(0)))
    for i in range(len(cfgs)):
        show_config(i, cfgs[i])

    var errs = List[RecorderError]()
    errs.append(RecorderError.invalid_config("bad"))
    errs.append(RecorderError.permission_denied("no mic"))
    errs.append(RecorderError.device_not_found("gone"))
    errs.append(RecorderError.device_lost("unplugged"))
    errs.append(RecorderError.io("disk full"))
    errs.append(RecorderError.unsupported("codec"))
    errs.append(RecorderError.backend("init"))
    for e in errs:
        print("error kind=" + String(e.kind) + " msg=" + e.to_string())

    show_level("silent", Level.silent())
    var m = Meter()
    print("meter0 level=" + bits(m.level().meter()) + " raw=" + bits(m.raw_level().meter()))
    m.push_db(Float32(0.0), Float32(0.0), Float64(0.01))
    show_level("push_db raw", m.raw_level())
    show_level("push_db level", m.level())
    m.push_db(Float32(-6.0), Float32(-20.0), Float64(0.05))
    show_level("push_db2 level", m.level())
    var samples = List[Float32]()
    samples.append(Float32(0.5))
    samples.append(Float32(-0.25))
    samples.append(Float32(0.125))
    samples.append(Float32(0.0))
    m.push_samples(samples, UInt32(8000))
    var r = m.raw_level()
    print("samples raw peak=" + bits(r.peak_db()) + " rms=" + bits(r.rms_db()))
