# Mojo side of the SILK PLC, pulses, stereo and decode golden. Draw-for-draw mirror of
# golden_rust_plc.rs (same Lcg from silk_rand_state, same draw order). Output starts at the line
# `== opus_silk_plc`. Run: sh crates/rune_audio/golden/opus_silk_plc/run.sh
from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.arith import (
    CODING_CONDITIONAL,
    CODING_INDEPENDENT,
    CODING_INDEPENDENT_NO_LTP_SCALING,
    KIND_LBRR,
    KIND_NORMAL,
    KIND_PACKET_LOST,
    MAX_FRAME_LEN,
)
from rune_audio.opus.silk.decode import decode_single_frame
from rune_audio.opus.silk.plc import plc_glue_frames, plc_process
from rune_audio.opus.silk.pulses import decode_pulses
from rune_audio.opus.silk.state import FrameControl
from rune_audio.opus.silk.stereo import decode_mid_only, decode_pred, ms_to_lr
from silk_rand_state import (
    Lcg,
    dump_channel,
    dump_stereo,
    draw_i16,
    draw_u8,
    put_bool,
    put_list,
    put_one,
    random_channel_state,
    random_stereo_state,
)


def put_prefix(mut out: String, name: String, vals: List[Int32], n: Int):
    var head = List[Int32]()
    for i in range(n):
        head.append(vals[i])
    put_list(out, name, head)


def fill_bytes(mut g: Lcg, n: Int) -> List[UInt8]:
    var v = List[UInt8]()
    for _ in range(n):
        v.append(UInt8(Int(draw_u8(g))))
    return v^


def main():
    var out0 = String("== opus_silk_plc\n")
    print(out0, end="")
    var g = Lcg(4242)
    for it in range(300):
        var c = random_channel_state(g)
        var st = random_stereo_state(g)
        # Valid configuration: fs 8/12/16 kHz, 2 or 4 subframes, consistent sizes on both sides.
        var fs = 8 + 4 * g.range(0, 2)
        var nb = 2 + 2 * g.range(0, 1)
        var sf = 5 * fs
        var fl = nb * sf
        c.fs_khz = fs
        c.nb_subfr = nb
        c.subfr_len = sf
        c.frame_len = fl
        c.lpc_order = 10 if fs == 8 else 16
        c.ltp_mem_len = 20 * fs
        c.n_frames_decoded = g.range(0, 2)
        c.loss_cnt = Int32(g.range(0, 5))
        c.plc.fs_khz = fs
        c.plc.nb_subfr = nb
        c.plc.subfr_len = sf
        var out = String()
        out += "iter " + String(it) + " fs " + String(fs) + " nb " + String(nb) + " fl " + String(fl) + "\n"

        # PLC: conceal a lost frame or update from a good one, then glue.
        var lost = g.range(0, 1) == 1
        var frame = List[Int32]()
        for _ in range(fl):
            frame.append(draw_i16(g))
        var ctrl = FrameControl()
        plc_process(c, ctrl, frame, lost)
        plc_glue_frames(c, frame)
        put_one(out, "lost", 1 if lost else 0)
        put_list(out, "plc.frame", frame)

        # Pulses, then stereo prediction and mid-only flag on the same range decoder.
        var buf1 = fill_bytes(g, 64)
        var signal_type = Int32(g.range(0, 2))
        var qoff = Int32(g.range(0, 1))
        var rd = RangeDecoder(buf1^)
        var pulses = decode_pulses(rd, signal_type, qoff, fl)
        put_prefix(out, "pulses", pulses, fl)
        var pred = List[Int32]()
        pred.append(0)
        pred.append(0)
        decode_pred(rd, pred)
        put_list(out, "pred", pred)
        var mo = decode_mid_only(rd)
        put_bool(out, "mid_only", mo)

        # Stereo unmixing on random mid/side buffers (2 lookahead samples in front).
        var mid = List[Int32]()
        var side = List[Int32]()
        for _ in range(fl + 2):
            mid.append(draw_i16(g))
        for _ in range(fl + 2):
            side.append(draw_i16(g))
        ms_to_lr(st, mid, side, pred, fs, fl)
        put_list(out, "ms.mid", mid)
        put_list(out, "ms.side", side)
        dump_stereo(out, st)

        # Full single-frame decode on a fresh range decoder.
        var buf2 = fill_bytes(g, 64)
        var kind_draw = g.range(0, 2)
        var kind = KIND_NORMAL
        if kind_draw == 1:
            kind = KIND_PACKET_LOST
        elif kind_draw == 2:
            kind = KIND_LBRR
        var coding_draw = g.range(0, 2)
        var coding = CODING_INDEPENDENT
        if coding_draw == 1:
            coding = CODING_INDEPENDENT_NO_LTP_SCALING
        elif coding_draw == 2:
            coding = CODING_CONDITIONAL
        var rd2 = RangeDecoder(buf2^)
        var decoded = decode_single_frame(c, rd2, kind, coding)
        put_list(out, "decode.out", decoded)
        dump_channel(out, c)
        print(out, end="")
