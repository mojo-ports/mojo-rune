# Golden driver: prints the same lines as golden/audio_input_error/src/main.rs (the upstream
# audio/types.rs, audio/buffer.rs, audio/input/error.rs and audio/input/ring.rs compiled by rustc).
# Diff the two outputs; f32 values are printed as raw bit patterns, byte buffers as hex.
# Not covered: audio/coreaudio_hal.rs (CoreAudio FFI, listeners, catch_unwind; platform part).
from std.memory import bitcast

from rune_media_av.audio.buffer import (
    PcmBuffer,
    PushResult,
    apply_gain_in_place,
    bounded_capacity_frames,
    quantum_frames,
)
from rune_media_av.audio.input.error import (
    AudioInputError,
    AudioInputState,
    INPUT_STATE_DEVICE_LOST,
    INPUT_STATE_RUNNING,
)
from rune_media_av.audio.input.ring import (
    SampleRing,
    chunk_rms_peak,
    decode_f32_le_into,
)
from rune_media_av.audio.types import (
    AudioOutputError,
    AudioPushError,
    PUSH_ERR_DEVICE_LOST,
    PUSH_ERR_DRAINING,
    PUSH_ERR_FORMAT_MISMATCH,
    PUSH_ERR_FULL,
    PUSH_ERR_PULL_MODE,
    PUSH_ERR_UNALIGNED,
    SampleFormat,
)


def hex8(x: Float32) -> String:
    var u = bitcast[DType.uint32](x)
    var digits = "0123456789abcdef"
    var out = String("")
    for k in range(8):
        var shift = UInt32((7 - k) * 4)
        var nib = Int((u >> shift) & UInt32(15))
        out += digits[byte=nib]
    return out


def hexb(b: List[UInt8], n: Int) -> String:
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(n):
        var v = Int(b[i])
        out += digits[byte=v // 16] + digits[byte=v % 16]
    return out


def f32_from_bits(u: UInt32) -> Float32:
    return bitcast[DType.float32](u)


def b2s(x: Bool) -> String:
    return "true" if x else "false"


def bits_list(xs: List[Float32], n: Int) -> String:
    var out = String("")
    for i in range(n):
        if i > 0:
            out += " "
        out += hex8(xs[i])
    return out


def push_str(r: PushResult) -> String:
    if r.is_ok():
        return "Ok(" + String(r.accepted) + ")"
    var k = r.error.kind
    if k == PUSH_ERR_FULL:
        return "Err(Full)"
    if k == PUSH_ERR_DRAINING:
        return "Err(Draining)"
    if k == PUSH_ERR_DEVICE_LOST:
        return "Err(DeviceLost)"
    if k == PUSH_ERR_FORMAT_MISMATCH:
        return "Err(FormatMismatch)"
    if k == PUSH_ERR_UNALIGNED:
        return "Err(Unaligned)"
    if k == PUSH_ERR_PULL_MODE:
        return "Err(PullMode)"
    return "Err(?)"


def ring_new_line(req: Int, ch: UInt16) -> String:
    var r = SampleRing(req, ch)
    return (
        "ring_new req=" + String(req) + " ch=" + String(Int(ch)) + " cap=" + String(r.capacity())
        + " len=" + String(r.size()) + " dropped=" + String(r.dropped_count())
    )


def bounded_line(sr: UInt32, fb: Int, ms: UInt64) -> String:
    var f = bounded_capacity_frames(sr, fb, ms * UInt64(1_000_000))
    return (
        "bounded sr=" + String(Int(sr)) + " fb=" + String(fb) + " ms=" + String(Int(ms))
        + " frames=" + String(f)
    )


def i16_le(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        var u = v & 0xFFFF
        out.append(UInt8(u & 0xFF))
        out.append(UInt8((u >> 8) & 0xFF))
    return out^


def f32_le(vals: List[Float32]) -> List[UInt8]:
    var out = List[UInt8]()
    for x in vals:
        var u = bitcast[DType.uint32](x)
        out.append(UInt8(u & UInt32(0xFF)))
        out.append(UInt8((u >> UInt32(8)) & UInt32(0xFF)))
        out.append(UInt8((u >> UInt32(16)) & UInt32(0xFF)))
        out.append(UInt8((u >> UInt32(24)) & UInt32(0xFF)))
    return out^


def main():
    # error.rs: Display and lifecycle state
    print("input_err " + AudioInputError.invalid_config("bad rate").to_string())
    print("input_err " + AudioInputError.device_not_found("mic0").to_string())
    print("input_err " + AudioInputError.permission_denied("denied").to_string())
    print("input_err " + AudioInputError.unsupported().to_string())
    print("input_err " + AudioInputError.open_failed("busy").to_string())
    var st_running = AudioInputState.running()
    var st_stopped = AudioInputState.stopped()
    var st_lost = AudioInputState.device_lost("unplugged")
    print("input_state running" if st_running.kind == INPUT_STATE_RUNNING else "input_state ?")
    print("input_state stopped" if st_stopped.kind != INPUT_STATE_RUNNING else "input_state ?")
    print("input_state device_lost " + st_lost.message if st_lost.kind == INPUT_STATE_DEVICE_LOST else "input_state ?")

    # types.rs: sample format width and output/push error Display
    print("fmt bytes=" + String(SampleFormat.i16().bytes_per_sample()))
    print("fmt bytes=" + String(SampleFormat.f32().bytes_per_sample()))
    print("out_err " + AudioOutputError.invalid_spec("zero rate").to_string())
    print("out_err " + AudioOutputError.device_not_found("spk").to_string())
    print("out_err " + AudioOutputError.unsupported().to_string())
    print("out_err " + AudioOutputError.open_failed("nope").to_string())
    print("push_err " + AudioPushError(PUSH_ERR_FULL).to_string())
    print("push_err " + AudioPushError(PUSH_ERR_DRAINING).to_string())
    print("push_err " + AudioPushError(PUSH_ERR_DEVICE_LOST).to_string())
    print("push_err " + AudioPushError(PUSH_ERR_FORMAT_MISMATCH).to_string())
    print("push_err " + AudioPushError(PUSH_ERR_UNALIGNED).to_string())
    print("push_err " + AudioPushError(PUSH_ERR_PULL_MODE).to_string())

    # ring.rs: construction clamping
    print(ring_new_line(0, 1))
    print(ring_new_line(5, 2))
    print(ring_new_line(24000, 2))
    print(ring_new_line(7, 3))
    print(ring_new_line(2_000_000, 1))
    print(ring_new_line(10, 0))
    print(ring_new_line(1, 4))

    # ring.rs: drop-oldest pushes and reads (2 channels, capacity 12)
    var r = SampleRing(12, UInt16(2))
    var a = List[Float32]()
    for i in range(8):
        a.append(Float32(i) * Float32(0.25))
    var d = r.push_drop_oldest(a)
    print("push a dropped=" + String(Int(d)) + " len=" + String(r.size()) + " total=" + String(Int(r.dropped_count())))
    var b: List[Float32] = [9.0, 10.0, 11.0, 12.0, 13.0, 14.0]
    d = r.push_drop_oldest(b)
    print("push b dropped=" + String(Int(d)) + " len=" + String(r.size()) + " total=" + String(Int(r.dropped_count())))
    var dst = List[Float32](length=5, fill=Float32(0.0))
    var n = r.try_read(dst)
    print("read n=" + String(n) + " " + bits_list(dst, n))
    var c: List[Float32] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0]
    d = r.push_drop_oldest(c)
    print("push c dropped=" + String(Int(d)) + " len=" + String(r.size()) + " total=" + String(Int(r.dropped_count())))
    var odd: List[Float32] = [0.5]
    d = r.push_drop_oldest(odd)
    print("push odd dropped=" + String(Int(d)) + " len=" + String(r.size()) + " total=" + String(Int(r.dropped_count())))
    var tr: List[Float32] = [0.5, 0.75, 1.0]
    d = r.push_drop_oldest(tr)
    print("push trailing dropped=" + String(Int(d)) + " len=" + String(r.size()) + " total=" + String(Int(r.dropped_count())))
    var t = r.record_dropped(7)
    print("record_dropped total=" + String(Int(t)))
    var dst2 = List[Float32](length=64, fill=Float32(0.0))
    n = r.try_read(dst2)
    print("read2 n=" + String(n) + " " + bits_list(dst2, n))
    n = r.try_read(dst2)
    print("read3 n=" + String(n))
    r.clear()
    print("cleared len=" + String(r.size()) + " cap=" + String(r.capacity()))

    # ring.rs: level helpers
    var rms_cases = List[List[Float32]]()
    rms_cases.append(List[Float32]())
    rms_cases.append([0.5, -0.5])
    rms_cases.append([f32_from_bits(0x7FC00000), 1.0, f32_from_bits(0x7F800000)])
    rms_cases.append([2.0, -3.0])
    rms_cases.append([0.1, 0.2, 0.3, 0.4])
    for rms_in in rms_cases:
        var rp = chunk_rms_peak(rms_in)
        print("rms_peak " + hex8(rp[0]) + " " + hex8(rp[1]))

    # ring.rs: little-endian decode with a trailing partial sample
    var wire = List[UInt8]()
    var v1: List[Float32] = [1.5]
    wire += f32_le(v1)
    wire += [UInt8(1), UInt8(2), UInt8(3)]
    var v2: List[Float32] = [-0.25]
    wire += f32_le(v2)
    var v3: List[Float32] = [f32_from_bits(0x7FC00000)]
    wire += f32_le(v3)
    var dec_out = List[Float32](length=1, fill=Float32(9.0))
    decode_f32_le_into(wire, dec_out)
    print("decode " + bits_list(dec_out, len(dec_out)))

    # buffer.rs: capacity and quantum helpers
    print(bounded_line(48_000, 8, 2_500))
    print(bounded_line(48_000, 8, 50))
    print(bounded_line(48_000, 8, 20_000))
    print(bounded_line(8_000, 2, 100))
    print(bounded_line(44_100, 0, 2_500))
    print(bounded_line(1_000_000, 4, 10_000))
    var srs: List[UInt32] = [0, 8_000, 44_100, 48_000, 96_000, 1_000_000]
    for sr in srs:
        print("quantum sr=" + String(Int(sr)) + " frames=" + String(quantum_frames(sr)))

    # buffer.rs: PcmBuffer push, queue state and error results
    var pb = PcmBuffer(SampleFormat.f32(), UInt32(48_000), UInt16(2), 8)
    print(
        "pcm new queued=" + String(pb.queued_frames()) + " free=" + String(pb.free_frames())
        + " free_bytes=" + String(pb.free_bytes()) + " empty=" + b2s(pb.is_empty())
    )
    var f_ok: List[Float32] = [0.5, -0.5, 0.25, -0.25, 1.0, -1.0]
    var pr = pb.push_f32(f_ok)
    print("push_f32 " + push_str(pr) + " queued=" + String(pb.queued_frames()) + " free=" + String(pb.free_frames()))
    var f_odd: List[Float32] = [0.5, 0.5, 0.5]
    print("push_f32 odd " + push_str(pb.push_f32(f_odd)))
    var i_mm: List[Int16] = [1, 2]
    print("push_i16 mismatch " + push_str(pb.push_i16(i_mm)))
    var f_empty = List[Float32]()
    print("push_f32 empty " + push_str(pb.push_f32(f_empty)))
    var f_fill = List[Float32](length=20, fill=Float32(0.1))
    pr = pb.push_f32(f_fill)
    print("push_f32 fill " + push_str(pr) + " queued=" + String(pb.queued_frames()) + " free=" + String(pb.free_frames()))
    var f_two: List[Float32] = [0.1, 0.1]
    print("push_f32 full " + push_str(pb.push_f32(f_two)))
    var out_b = List[UInt8](length=16, fill=UInt8(0))
    var got = pb.peek_scaled(3, Float32(0.5), False, out_b)
    print("peek half n=" + String(got) + " bytes=" + hexb(out_b, got * 8))
    got = pb.peek_scaled(2, Float32(1.0), True, out_b)
    print("peek muted n=" + String(got) + " bytes=" + hexb(out_b, got * 8))
    pb.commit_read(2)
    print("commit queued=" + String(pb.queued_frames()) + " free=" + String(pb.free_frames()))
    var rw = pb.rewind_tail(UInt64(1))
    print("rewind n=" + String(rw) + " queued=" + String(pb.queued_frames()) + " free=" + String(pb.free_frames()))
    got = pb.peek_scaled(8, Float32(1.0), False, out_b)
    print("peek after rewind n=" + String(got) + " bytes=" + hexb(out_b, got * 8))
    pb.clear()
    print("clear queued=" + String(pb.queued_frames()) + " empty=" + b2s(pb.is_empty()))

    var pi = PcmBuffer(SampleFormat.i16(), UInt32(48_000), UInt16(1), 4)
    var i_push: List[Int16] = [100, -200, 32767]
    print("pcm i16 push " + push_str(pi.push_i16(i_push)))
    var f_mm: List[Float32] = [0.5]
    print("pcm i16 f32 mismatch " + push_str(pi.push_f32(f_mm)))
    var by_odd: List[UInt8] = [UInt8(1), UInt8(2), UInt8(3)]
    print("pcm i16 bytes unaligned " + push_str(pi.push_bytes(by_odd)))
    var by_ok: List[UInt8] = [UInt8(1), UInt8(0), UInt8(2), UInt8(0)]
    print("pcm i16 bytes " + push_str(pi.push_bytes(by_ok)))
    var out_i = List[UInt8](length=8, fill=UInt8(0))
    got = pi.peek_scaled(8, Float32(0.5), False, out_i)
    print("i16 peek n=" + String(got) + " bytes=" + hexb(out_i, got * 2))
    var e = PcmBuffer.empty(SampleFormat.i16(), UInt16(2))
    print("empty queued=" + String(e.queued_frames()) + " free=" + String(e.free_frames()) + " free_bytes=" + String(e.free_bytes()))

    # buffer.rs: gain on raw bytes
    var g16_vals: List[Int] = [1000, -1000, 32767, -32768]
    var g16 = i16_le(g16_vals)
    apply_gain_in_place(SampleFormat.i16(), g16, Float32(0.333), False)
    print("gain i16 0.333 " + hexb(g16, len(g16)))
    var g16b_vals: List[Int] = [1000, -1000]
    var g16b = i16_le(g16b_vals)
    apply_gain_in_place(SampleFormat.i16(), g16b, Float32(1.0), True)
    print("gain i16 muted " + hexb(g16b, len(g16b)))
    var gf_vals: List[Float32] = [0.75, f32_from_bits(0x7FC00000), -2.0]
    var gf = f32_le(gf_vals)
    apply_gain_in_place(SampleFormat.f32(), gf, Float32(0.5), False)
    print("gain f32 0.5 " + hexb(gf, len(gf)))
    var gf2_vals: List[Float32] = [0.75, 1.0]
    var gf2 = f32_le(gf2_vals)
    apply_gain_in_place(SampleFormat.f32(), gf2, f32_from_bits(0x7F800000), False)
    print("gain f32 inf " + hexb(gf2, len(gf2)))
    var gf3_vals: List[Float32] = [0.75]
    var gf3 = f32_le(gf3_vals)
    apply_gain_in_place(SampleFormat.f32(), gf3, Float32(1.0), False)
    print("gain f32 unity " + hexb(gf3, len(gf3)))
