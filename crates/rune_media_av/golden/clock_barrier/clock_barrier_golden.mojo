# Golden driver: prints the same lines as golden/clock_barrier/src/main.rs (the upstream
# rune-media-av clock/mod.rs and clock/barrier.rs compiled by rustc). Diff the two outputs.
from rune_media_av.clock.barrier import ReadinessKind, SeekReceipt
from rune_media_av.clock.mod import FrameClock
from rune_media_surface.clock.rational import FrameIndex, FrameRate, RationalTime


def b(x: Bool) -> String:
    return "true" if x else "false"


def rt(t: RationalTime) -> String:
    return String(t.num()) + "/" + String(t.den())


def rate_str(r: FrameRate) -> String:
    return String(r.num()) + "/" + String(r.den())


@fieldwise_init
struct Decoded(Copyable, ImplicitlyCopyable):
    var frame: Int64
    var num: Int128
    var den: UInt128


def decode(r: SeekReceipt) -> Decoded:
    return Decoded(r.frame().get(), r.presentation_time().num(), r.presentation_time().den())


def main() raises:
    # A: realtime drops under load (10 minutes with stalls), both NTSC rates.
    var rates_a: List[FrameRate] = [FrameRate.NTSC_23_976, FrameRate.NTSC_29_97]
    for rate in rates_a:
        print("A rate=" + rate_str(rate))
        var clock = FrameClock.realtime(rate)
        var first = clock.sync_audio_duration(UInt128(0))
        print(
            "A first frame="
            + String(first.frame.get())
            + " changed="
            + b(first.frame_changed)
            + " dropped="
            + String(first.dropped_frames)
            + " av="
            + rt(first.av_offset)
        )
        var elapsed: UInt64 = 0
        var countdown: Int = 0
        var i: UInt64 = 0
        while elapsed < 600000:
            var adv: UInt64
            if countdown == 0:
                countdown = 19
                adv = 250
            else:
                countdown -= 1
                adv = 16
            elapsed = min(elapsed + adv, UInt64(600000))
            var step = clock.sync_audio_duration(UInt128(elapsed) * UInt128(1000000))
            i += 1
            if i <= 30 or i % 97 == 0:
                print(
                    "A step="
                    + String(i)
                    + " ms="
                    + String(elapsed)
                    + " frame="
                    + String(step.frame.get())
                    + " changed="
                    + b(step.frame_changed)
                    + " dropped="
                    + String(step.dropped_frames)
                    + " total="
                    + String(step.total_dropped_frames)
                    + " av="
                    + rt(step.av_offset)
                )
        print(
            "A end steps="
            + String(i)
            + " frame="
            + String(clock.current_frame().get())
            + " total_dropped="
            + String(clock.total_dropped_frames())
        )

    # B: sample-counter sync at 48 kHz, drift check over 10 minutes.
    var cases_b: List[Tuple[FrameRate, UInt64]] = [
        (FrameRate.NTSC_23_976, UInt64(1024)),
        (FrameRate.NTSC_29_97, UInt64(512)),
    ]
    for entry in cases_b:
        var rate = entry[0]
        var quantum = entry[1]
        print("B rate=" + rate_str(rate) + " quantum=" + String(quantum))
        var clock = FrameClock.realtime(rate)
        var total: UInt64 = 600 * 48000
        var s: UInt64 = 0
        var i: UInt64 = 0
        var dropped_sum: UInt64 = 0
        while s <= total:
            var step = clock.sync_audio_samples(s, UInt32(48000))
            dropped_sum += step.dropped_frames
            i += 1
            if i % 4000 == 0:
                print(
                    "B step="
                    + String(i)
                    + " samples="
                    + String(s)
                    + " frame="
                    + String(step.frame.get())
                    + " av="
                    + rt(step.av_offset)
                )
            s += quantum
        var end = clock.sync_audio_samples(total, UInt32(48000))
        print(
            "B end frame="
            + String(end.frame.get())
            + " av="
            + rt(end.av_offset)
            + " dropped_sum="
            + String(dropped_sum)
            + " total="
            + String(clock.total_dropped_frames())
        )

    # C: stepped zero -> N -> zero round trip.
    var rates_c: List[FrameRate] = [
        FrameRate.NTSC_23_976,
        FrameRate.NTSC_29_97,
        FrameRate.FPS_24,
        FrameRate.FPS_30,
        FrameRate.FPS_60,
    ]
    for rate in rates_c:
        var clock = FrameClock.stepped(rate)
        var n = 200
        var fwd = List[Decoded]()
        fwd.append(decode(clock.receipt().value()))
        for _ in range(n):
            var r = clock.step_next()
            fwd.append(decode(r))
        var mismatches = 0
        for k in range(n - 1, -1, -1):
            var r = clock.step_prev()
            var got = decode(r)
            if got.frame != fwd[k].frame or got.num != fwd[k].num or got.den != fwd[k].den:
                mismatches += 1
        print(
            "C rate="
            + rate_str(rate)
            + " n="
            + String(n)
            + " mismatches="
            + String(mismatches)
            + " end_frame="
            + String(clock.current_frame().get())
            + " end_time="
            + rt(clock.presentation_time())
        )
        for k in range(0, n + 1, 50):
            print(
                "C fwd k="
                + String(k)
                + " frame="
                + String(fwd[k].frame)
                + " time="
                + String(fwd[k].num)
                + "/"
                + String(fwd[k].den)
            )

    # D: barrier transcript (decoders, images, fonts, duplicates, stale tokens, failures).
    var clock = FrameClock.stepped(FrameRate.NTSC_23_976)
    var r = clock.seek_frame(FrameIndex(42))
    print(
        "D seek frame="
        + String(r.frame().get())
        + " time="
        + rt(r.presentation_time())
        + " gen="
        + String(r.generation())
    )
    var kinds: List[ReadinessKind] = [
        ReadinessKind.VideoDecoder,
        ReadinessKind.VideoDecoder,
        ReadinessKind.Image,
        ReadinessKind.Font,
    ]
    var tokens = clock.register_readiness_many(kinds)
    for t in tokens:
        print(
            "D token id="
            + String(t.id())
            + " gen="
            + String(t.generation())
            + " frame="
            + String(t.frame().get())
            + " kind="
            + t.kind().to_string()
        )
    var bar = clock.barrier().value().copy()
    print(
        "D counts total="
        + String(bar.total_count())
        + " pending="
        + String(bar.pending_count())
        + " vd="
        + String(bar.pending_by_kind(ReadinessKind.VideoDecoder))
        + " img="
        + String(bar.pending_by_kind(ReadinessKind.Image))
        + " font="
        + String(bar.pending_by_kind(ReadinessKind.Font))
    )
    var dec_a = tokens[0]
    var dec_b = tokens[1]
    var img = tokens[2]
    var font = tokens[3]
    print("D " + clock.mark_ready(dec_a).to_string())
    print("D " + clock.mark_ready(dec_a).to_string())
    print("D " + clock.mark_ready(img).to_string())
    print("D " + clock.mark_ready(dec_b).to_string())
    print("D ready_before_font=" + b(clock.is_stepped_frame_ready()))
    print("D " + clock.mark_ready(font).to_string())
    print(
        "D ready_after="
        + b(clock.is_stepped_frame_ready())
        + " status="
        + clock.barrier_status().value().to_string()
    )

    var c2 = FrameClock.stepped(FrameRate.NTSC_29_97)
    var r10 = c2.seek_frame(FrameIndex(10))
    var stale_dec = c2.register_readiness(ReadinessKind.VideoDecoder)
    var stale_img = c2.register_readiness(ReadinessKind.Image)
    var r11 = c2.step_next()
    print(
        "D stale r10_gen="
        + String(r10.generation())
        + " r11_frame="
        + String(r11.frame().get())
        + " r11_gen="
        + String(r11.generation())
    )
    var live_dec = c2.register_readiness(ReadinessKind.VideoDecoder)
    var live_font = c2.register_readiness(ReadinessKind.Font)
    print("D " + c2.mark_ready(stale_dec).to_string())
    print("D " + c2.mark_failed(stale_img, "cancelled").to_string())
    print("D status=" + c2.barrier_status().value().to_string())
    c2.set_rate(FrameRate.FPS_24)
    print("D rate_changed frame=" + String(c2.current_frame().get()))
    print("D " + c2.mark_ready(live_dec).to_string())
    print("D " + c2.mark_ready(live_font).to_string())

    var c3 = FrameClock.stepped(FrameRate.FPS_24)
    var r7 = c3.seek_frame(FrameIndex(7))
    var fimg = c3.register_readiness(ReadinessKind.Image)
    var ffont = c3.register_readiness(ReadinessKind.Font)
    print("D fail frame=" + String(r7.frame().get()))
    print("D " + c3.mark_failed(fimg, "corrupt PNG header").to_string())
    print("D finished=" + b(c3.barrier().value().is_finished()))
    print("D " + c3.mark_ready(ffont).to_string())
    var b3 = c3.barrier().value().copy()
    print("D finished=" + b(b3.is_finished()) + " ready=" + b(c3.is_stepped_frame_ready()))
    for f in b3.failures():
        print("D failure id=" + String(f.token().id()) + " reason=" + f.reason())

    # E: mode guards and error text.
    var rtc = FrameClock.realtime(FrameRate.FPS_30)
    try:
        _ = rtc.seek_frame(FrameIndex(1))
    except e:
        print("E " + String(e))
    try:
        _ = rtc.register_readiness(ReadinessKind.VideoDecoder)
    except e:
        print("E " + String(e))
    try:
        _ = rtc.sync_audio_samples(100, UInt32(0))
    except e:
        print("E " + String(e))
    var sc = FrameClock.stepped(FrameRate.FPS_30)
    try:
        _ = sc.sync_audio(RationalTime.from_secs(1))
    except e:
        print("E " + String(e))
    try:
        _ = sc.sync_audio_duration(UInt128(1000000000))
    except e:
        print("E " + String(e))
