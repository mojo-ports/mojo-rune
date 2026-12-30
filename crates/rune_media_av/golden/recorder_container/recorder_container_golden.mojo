# Golden driver: prints the same lines as golden/recorder_container/main.rs (the upstream
# recorder/container.rs and recorder/error.rs compiled by rustc). Diff the two outputs (run.sh).
from std.math import inf, nan

from rune_media_av.recorder.container import (
    OPUS_DEFAULT_PRE_SKIP,
    OPUS_SAMPLE_RATE,
    WavFileWriter,
    WebmFileWriter,
    encode_vint,
    encode_vint_fixed_8,
    f32_to_i16,
    opus_head,
    wav_header,
)


def hex_of(b: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(len(b)):
        var v = Int(b[i])
        out += digits[byte=v >> 4]
        out += digits[byte=v & 15]
    return out


def pad4(n: Int) -> String:
    var s = String(n)
    var pad = String("")
    for _ in range(4 - s.byte_length()):
        pad += "0"
    return pad + s


def dump_chunks(label: String, data: List[UInt8]):
    var off = 0
    while off < len(data):
        var end = min(off + 64, len(data))
        var chunk = List[UInt8]()
        for i in range(off, end):
            chunk.append(data[i])
        print(label + " " + pad4(off) + " " + hex_of(chunk))
        off += 64


def main() raises:
    print("consts rate=" + String(Int(OPUS_SAMPLE_RATE)) + " pre_skip=" + String(Int(OPUS_DEFAULT_PRE_SKIP)))

    var wav_cases = List[Tuple[UInt32, UInt16, UInt32]]()
    wav_cases.append((UInt32(48000), UInt16(1), UInt32(0)))
    wav_cases.append((UInt32(44100), UInt16(2), UInt32(1000)))
    wav_cases.append((UInt32(8000), UInt16(0), UInt32(5)))
    wav_cases.append((UInt32(192000), UInt16(2), UInt32(4294967295)))
    for c in wav_cases:
        var sr, ch, data = c[0], c[1], c[2]
        print(
            "wav_header sr=" + String(Int(sr)) + " ch=" + String(Int(ch)) + " data=" + String(Int(data)) + " "
            + hex_of(wav_header(sr, ch, data))
        )

    var samples = List[Float32]()
    samples.append(Float32(0.0))
    samples.append(Float32(0.5))
    samples.append(Float32(-0.5))
    samples.append(Float32(1.0))
    samples.append(Float32(-1.0))
    samples.append(Float32(2.0))
    samples.append(Float32(-2.0))
    samples.append(Float32(0.25))
    samples.append(Float32(nan[DType.float32]()))
    samples.append(Float32(inf[DType.float32]()))
    samples.append(Float32(-inf[DType.float32]()))
    samples.append(Float32(0.99999))
    samples.append(Float32(-0.99999))
    samples.append(Float32(0.000015258789))
    samples.append(Float32(0.00001))
    samples.append(Float32(-0.00001))
    samples.append(Float32(0.5) / Float32(32767.0))
    samples.append(Float32(1.5) / Float32(32767.0))
    samples.append(Float32(0.75))
    for i in range(len(samples)):
        print("f32_to_i16 #" + String(i) + " = " + String(Int(f32_to_i16(samples[i]))))

    var heads = List[Tuple[UInt8, UInt32, UInt16]]()
    heads.append((UInt8(2), UInt32(48000), UInt16(312)))
    heads.append((UInt8(1), UInt32(44100), UInt16(0)))
    heads.append((UInt8(255), UInt32(8000), UInt16(65535)))
    for h in heads:
        var ch, sr, pre = h[0], h[1], h[2]
        print(
            "opus_head ch=" + String(Int(ch)) + " sr=" + String(Int(sr)) + " pre=" + String(Int(pre)) + " "
            + hex_of(opus_head(ch, sr, pre))
        )

    var vints = List[UInt64]()
    vints.append(UInt64(0))
    vints.append(UInt64(1))
    vints.append(UInt64(126))
    vints.append(UInt64(127))
    vints.append(UInt64(128))
    vints.append(UInt64(300))
    vints.append(UInt64(16382))
    vints.append(UInt64(16383))
    vints.append(UInt64(16384))
    vints.append(UInt64(1) << UInt64(32))
    vints.append((UInt64(1) << UInt64(56)) - UInt64(2))
    for v in vints:
        print("encode_vint " + String(Int(v)) + " " + hex_of(encode_vint(v)))

    var fixed = List[UInt64]()
    fixed.append(UInt64(0))
    fixed.append(UInt64(1))
    fixed.append(UInt64(1000))
    fixed.append((UInt64(1) << UInt64(56)) - UInt64(2))
    fixed.append((UInt64(1) << UInt64(56)) - UInt64(1))
    for v in fixed:
        print("encode_vint_fixed_8 " + String(Int(v)) + " " + hex_of(encode_vint_fixed_8(v)))

    # WAV in memory: deterministic PCM (no transcendental functions, so both sides agree).
    var w = WavFileWriter.create_memory(UInt32(48000), UInt16(2))
    var block = List[Float32]()
    for i in range(1000):
        var q = Float32(Int((i * 37) % 201)) - Float32(100.0)
        block.append(q / Float32(100.0) * Float32(1.3))
    for _ in range(40):
        w.write_pcm(block)
    var head17 = List[Float32]()
    for i in range(17):
        head17.append(block[i])
    w.write_pcm(head17)
    var empty = List[Float32]()
    w.write_pcm(empty)
    var wav = w^.finalize()
    print("wav len=" + String(len(wav)))
    dump_chunks("wav", wav)

    # WebM/EBML in memory: packets across two 5 s clusters.
    var m = WebmFileWriter.create_memory(UInt32(48000), UInt16(2), UInt16(312))
    for i in range(8):
        var pkt = List[UInt8]()
        pkt.append(UInt8(0xFC))
        pkt.append(UInt8(i))
        for j in range(40 + i):
            pkt.append(UInt8((j * 3 + i) & 255))
        m.write_packet(UInt64(i * 1250), pkt)
    var webm = m^.finalize(Float64(10000.0))
    print("webm len=" + String(len(webm)))
    dump_chunks("webm", webm)
