# Golden driver: prints the same lines as golden/audio_clip_gain/src/main.rs (the upstream gain.rs and
# rate.rs compiled by rustc). Diff the two outputs; f32 values are printed as raw bit patterns.
from std.memory import bitcast

from rune_media_av.audio.clip.gain import Duration, GainEnvelope, GainTransition
from rune_media_av.audio.clip.rate import (
    MAX_RATE,
    MIN_RATE,
    RationalPhase,
    compute_step_rational,
    gcd_u128,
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


def probe(label: String, env: GainEnvelope, heards: List[UInt64]) -> String:
    var line = label + " vol=" + hex8(env.volume()) + " muted=" + ("true" if env.is_muted() else "false")
    for h in heards:
        line += " h" + String(h) + ":e=" + hex8(env.envelope_gain_at(h)) + " f=" + hex8(env.effective_gain_at(h))
    return line


def render(label: String, env: GainEnvelope, start: UInt64, frames: Int, channels: Int) -> String:
    var buf = List[Float32](length=frames * channels, fill=1.0)
    env.apply_frames(buf, start, frames, channels)
    var line = label
    for i in range(len(buf)):
        line += " " + hex8(buf[i])
    return line


def step_line(cr: UInt32, orate: UInt32, r: Float32) -> String:
    var p = compute_step_rational(cr, orate, r)
    return "step " + String(cr) + " " + String(orate) + " " + hex8(r) + " -> " + String(p[0]) + "/" + String(p[1])


def phase_line(n: UInt128, d: UInt128) -> String:
    var p = RationalPhase.reduced(n, d)
    return "phase " + String(n) + "/" + String(d) + " -> " + String(p.num) + "/" + String(p.den)


def main() raises:
    var sr: UInt32 = 48000
    print("consts min=" + hex8(MIN_RATE) + " max=" + hex8(MAX_RATE))

    # A/B: construction and clamping
    var news: List[Float32] = [0.5, 1.0, Float32(0.0) / Float32(0.0), 2.0, -1.0, 1.0 / Float32(0.0)]
    var newm: List[Bool] = [False, True, False, False, False, True]
    var newl: List[String] = ["0.5", "1", "NaN", "2", "-1", "inf"]
    var newmm: List[String] = ["false", "true", "false", "false", "false", "true"]
    var hz: List[UInt64] = [0, 10]
    for i in range(len(news)):
        var env = GainEnvelope.new(news[i], newm[i])
        print(probe("new(" + newl[i] + "," + newmm[i] + ")", env, hz))

    # C: linear fade out 5 ms
    var c = GainEnvelope.new(1.0, False)
    c.queue_volume(0.0, GainTransition.Linear(Duration.from_millis(5)), False, 0)
    c.apply_pending(0, sr)
    var ch: List[UInt64] = [0, 1, 100, 239, 240, 241, 300, 1000]
    print(probe("C-pending", c, ch))
    print(render("C-render0", c, 0, 600, 2))
    print(render("C-render1", c, 600, 600, 2))

    # D: exponential 0.8 -> 0.1 over 10 ms
    var d = GainEnvelope.new(0.8, False)
    d.queue_volume(0.1, GainTransition.Exponential(Duration.from_millis(10)), False, 0)
    d.apply_pending(0, sr)
    var dh: List[UInt64] = [0, 50, 200, 480, 481, 1000]
    print(probe("D", d, dh))
    print(render("D-a", d, 0, 256, 2))
    print(render("D-b", d, 256, 256, 2))
    print(render("D-c", d, 512, 512, 2))

    # E: exponential to zero (floor path)
    var e = GainEnvelope.new(0.6, False)
    e.queue_volume(0.0, GainTransition.Exponential(Duration.from_millis(3)), False, 0)
    e.apply_pending(0, sr)
    print(render("E", e, 0, 400, 1))

    # F: target (RC) decay tau 20 ms
    var f = GainEnvelope.new(1.0, False)
    f.queue_volume(0.2, GainTransition.Target(Duration.from_millis(20)), False, 0)
    f.apply_pending(0, sr)
    var fh: List[UInt64] = [0, 960, 4800, 20000]
    print(probe("F", f, fh))
    print(render("F-a", f, 0, 512, 2))
    print(render("F-b", f, 512, 4096, 2))
    print(render("F-c", f, 4608, 2000, 2))

    # G: immediate snap
    var g = GainEnvelope.new(0.2, False)
    g.queue_volume(0.3, GainTransition.Linear(Duration.from_millis(10)), True, 0)
    var gh: List[UInt64] = [0, 5]
    print(probe("G", g, gh))
    print(render("G", g, 0, 16, 2))

    # H: mute out and back in
    var h = GainEnvelope.new(0.9, False)
    h.queue_muted(True, Duration.from_millis(5), False, 0)
    h.apply_pending(0, sr)
    var h1: List[UInt64] = [0, 120, 240, 500]
    print(probe("H1", h, h1))
    print(render("H1", h, 0, 600, 2))
    h.queue_muted(False, Duration.from_millis(5), False, 700)
    h.apply_pending(700, sr)
    var h2: List[UInt64] = [700, 800, 940, 1000]
    print(probe("H2", h, h2))
    print(render("H2", h, 700, 600, 2))

    # I: volume ramp while muted advances silently
    var i_env = GainEnvelope.new(1.0, True)
    i_env.queue_volume(0.25, GainTransition.Linear(Duration.from_millis(10)), False, 0)
    i_env.apply_pending(0, sr)
    print(render("I-muted", i_env, 0, 1000, 2))
    i_env.queue_muted(False, Duration.from_millis(5), False, 1000)
    i_env.apply_pending(1000, sr)
    print(render("I-unmute", i_env, 1000, 800, 2))

    # J: rebase during a Target fade
    var j = GainEnvelope.new(1.0, False)
    j.queue_volume(0.0, GainTransition.Target(Duration.from_millis(4)), False, 0)
    j.apply_pending(0, sr)
    print(render("J-pre", j, 0, 300, 2))
    j.rebase_to_zero_from(300, sr)
    var jh: List[UInt64] = [0, 1, 50, 200]
    print(probe("J-post", j, jh))
    print(render("J-post", j, 0, 400, 2))

    # K: prune then query
    var k = GainEnvelope.new(0.4, False)
    k.queue_volume(0.9, GainTransition.Linear(Duration.from_millis(2)), False, 0)
    k.apply_pending(0, sr)
    k.queue_volume(0.1, GainTransition.Linear(Duration.from_millis(2)), False, 500)
    k.apply_pending(500, sr)
    k.prune_before(400)
    var kh: List[UInt64] = [400, 500, 600, 700]
    print(probe("K", k, kh))
    print(render("K", k, 400, 400, 2))

    # L: snap_to_target after pending ramps
    var l_env = GainEnvelope.new(0.4, False)
    l_env.queue_volume(0.7, GainTransition.Linear(Duration.from_millis(2)), False, 0)
    l_env.snap_to_target()
    var lh: List[UInt64] = [0, 10]
    print(probe("L", l_env, lh))

    # M: zero-length and zero-rate transitions
    var m = GainEnvelope.new(0.5, False)
    m.queue_volume(0.5, GainTransition.Linear(Duration.zero()), False, 0)
    m.queue_volume(0.25, GainTransition.Target(Duration.zero()), False, 0)
    m.apply_pending(0, sr)
    var mh: List[UInt64] = [0, 10]
    print(probe("M1", m, mh))
    m.queue_volume(0.75, GainTransition.Exponential(Duration.from_millis(1)), False, 10)
    m.apply_pending(10, 0)
    var mh2: List[UInt64] = [10, 11, 50]
    print(probe("M2-sr0", m, mh2))
    print(render("M2", m, 10, 64, 1))

    # N: sub-millisecond and non-round durations at 44.1 kHz
    var n = GainEnvelope.new(0.0, False)
    n.queue_volume(1.0, GainTransition.Linear(Duration.from_nanos(333333)), False, 0)
    n.apply_pending(0, 44100)
    print(render("N", n, 0, 64, 1))
    var n2 = GainEnvelope.new(0.5, False)
    n2.queue_volume(0.125, GainTransition.Target(Duration.from_micros(1500)), False, 0)
    n2.apply_pending(0, 44100)
    print(render("N2", n2, 0, 300, 1))

    # R: step rational
    print(step_line(44100, 48000, 1.0))
    print(step_line(48000, 44100, 0.5))
    print(step_line(22050, 96000, 2.5))
    print(step_line(44100, 48000, 0.01))
    print(step_line(8000, 192000, 64.0))
    print(step_line(44100, 48000, 1.337))
    print(step_line(96000, 0, 1.0))
    print(step_line(44100, 48000, 100.0))
    print(step_line(44100, 48000, 0.0))
    print(step_line(44100, 48000, 3.3))

    # P: RationalPhase::reduced including wide denominators
    print(phase_line(UInt128(0), UInt128(7)))
    print(phase_line(UInt128(6), UInt128(4)))
    print(phase_line(UInt128(12345), UInt128(1) << 40))
    print(phase_line(UInt128(987654321987654321), UInt128(1000000000000000000)))
    print(phase_line(UInt128(12345678901234567890123), (UInt128(1) << 100) + 7))
    print(phase_line((UInt128(1) << 90) + 3, (UInt128(1) << 95) + 11))
    print("gcd " + String(gcd_u128(UInt128(0), UInt128(0))))
    print("gcd " + String(gcd_u128(UInt128(1) << 100, UInt128(1) << 60)))
