# Golden driver: replays the same deterministic event trace as main.rs (the upstream
# rune-media-av audio/machine.rs and machine/rewind.rs compiled by rustc) through the Mojo `step`,
# and prints the same lines. run.sh diffs the two outputs.
from rune_media_av.audio.machine.mod import (
    EFFECT_CLEAR_BUFFER,
    EFFECT_EMIT,
    EFFECT_REWIND_TAIL,
    EFFECT_WAKE_WORKER,
    EV_DEVICE_FLUSHED,
    EV_DEVICE_LOST,
    EV_DEVICE_REBOUND,
    EV_DEVICE_UNDERRUN,
    EV_DRAIN_POLL,
    EV_DRY_POLL,
    EV_FINISH,
    EV_FLUSH,
    EV_INTERRUPTED,
    EV_OBSERVE,
    EV_PAUSE,
    EV_PAUSE_FLUSHED,
    EV_PLAY,
    EV_PUSHED,
    EV_RESUMED,
    EV_WROTE,
    EV_WROTE_WHILE_PAUSED,
    PHASE_DEVICE_LOST,
    PHASE_DRAINING,
    PHASE_ENDED,
    PHASE_INTERRUPTED,
    PHASE_PAUSED,
    PHASE_PLAYING,
    Effect,
    Event,
    Phase,
    PendingDevice,
    step,
)
from rune_media_av.audio.types import (
    AudioEvent,
    EVENT_DEVICE_CHANGED,
    EVENT_DEVICE_LOST,
    EVENT_ENDED,
    EVENT_INTERRUPTED,
    EVENT_RESUMED,
    EVENT_UNDERRUN,
)
from rune_time.clock import Instant


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def below(mut self, n: UInt64) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return (self.s >> 16) % n


def b(x: Bool) -> String:
    return "1" if x else "0"


def pend(p: PendingDevice) -> String:
    if not p.present:
        return "-"
    if p.flush_only:
        return "F"
    return "R" + String(p.total_written) + "/" + String(p.heard_floor)


def dump(p: Phase) -> String:
    var k = p.kind
    if k == PHASE_PAUSED:
        return "Paused h=" + String(p.heard) + " rd=" + b(p.resume_draining) + " p=" + pend(p.pending)
    if k == PHASE_PLAYING:
        return (
            "Playing h=" + String(p.heard)
            + " w=" + String(p.written)
            + " sb=" + String(p.segment_base)
            + " l=" + String(p.latency)
            + " at=" + String(p.anchor_at.nanos)
            + " ah=" + String(p.anchor_heard)
            + " st=" + b(p.started)
            + " ur=" + b(p.underrun)
            + " p=" + pend(p.pending)
        )
    if k == PHASE_DRAINING:
        var dp = "-"
        if p.drain_has_progress:
            dp = String(p.drain_best) + "@" + String(p.drain_since.nanos)
        return (
            "Draining h=" + String(p.heard)
            + " w=" + String(p.written)
            + " sb=" + String(p.segment_base)
            + " l=" + String(p.latency)
            + " at=" + String(p.anchor_at.nanos)
            + " ah=" + String(p.anchor_heard)
            + " dp=" + dp
            + " p=" + pend(p.pending)
        )
    if k == PHASE_INTERRUPTED:
        return (
            "Interrupted h=" + String(p.heard)
            + " tw=" + String(p.total_written)
            + " rd=" + b(p.resume_draining)
            + " p=" + pend(p.pending)
        )
    if k == PHASE_ENDED:
        return "Ended h=" + String(p.heard)
    return "DeviceLost h=" + String(p.heard) + " r=" + p.reason


def ev_str(e: AudioEvent) -> String:
    if e.kind == EVENT_UNDERRUN:
        return "Underrun"
    if e.kind == EVENT_DEVICE_CHANGED:
        return "DeviceChanged(" + String(e.sample_rate) + "/" + String(e.channels) + ")"
    if e.kind == EVENT_INTERRUPTED:
        return "Interrupted"
    if e.kind == EVENT_RESUMED:
        return "Resumed"
    if e.kind == EVENT_ENDED:
        return "Ended"
    if e.kind == EVENT_DEVICE_LOST:
        return "DeviceLost(" + e.message + ")"
    return "?"


def fx_str(items: List[Effect]) -> String:
    var parts = String("[")
    for j in range(len(items)):
        if j > 0:
            parts += ","
        var e = items[j]
        if e.kind == EFFECT_WAKE_WORKER:
            parts += "W"
        elif e.kind == EFFECT_CLEAR_BUFFER:
            parts += "C"
        elif e.kind == EFFECT_REWIND_TAIL:
            parts += "R" + String(e.amount)
        elif e.kind == EFFECT_EMIT:
            parts += "E(" + ev_str(e.event) + ")"
    parts += "]"
    return parts


def kind_of(k: Int) -> Int:
    if k == 0:
        return EV_PLAY
    if k == 1:
        return EV_PAUSE
    if k == 2:
        return EV_FLUSH
    if k == 3:
        return EV_FINISH
    if k == 4:
        return EV_PUSHED
    if k == 5:
        return EV_OBSERVE
    if k == 6:
        return EV_DEVICE_FLUSHED
    if k == 7:
        return EV_PAUSE_FLUSHED
    if k == 8:
        return EV_WROTE_WHILE_PAUSED
    if k == 9:
        return EV_WROTE
    if k == 10:
        return EV_DRY_POLL
    if k == 11:
        return EV_DEVICE_UNDERRUN
    if k == 12:
        return EV_DRAIN_POLL
    if k == 13:
        return EV_INTERRUPTED
    if k == 14:
        return EV_RESUMED
    if k == 15:
        return EV_DEVICE_REBOUND
    return EV_DEVICE_LOST


def main() raises:
    var rate = UInt32(48000)
    var rng = Rng(12345)
    var phase = Phase.paused(0, False, PendingDevice.none())
    var now = 1000000000
    var names: List[String] = [
        "play", "pause", "flush", "finish", "pushed", "observe", "device_flushed",
        "pause_flushed", "wrote_while_paused", "wrote", "dry_poll", "device_underrun",
        "drain_poll", "interrupted", "resumed", "device_rebound", "device_lost",
    ]
    var rates: List[UInt32] = [UInt32(44100), UInt32(48000), UInt32(96000)]
    for i in range(1200):
        if i > 0 and i % 100 == 0:
            phase = Phase.paused(0, False, PendingDevice.none())
            print("reset i=" + String(i))
        var d = rng.below(30000000)
        var k = Int(rng.below(17))
        if k == 16 and rng.below(20) != 0:
            k = 4
        var frames = rng.below(3000)
        var fw = rng.below(500)
        var lat = rng.below(4000)
        var lat0 = UInt64(0) if rng.below(4) == 0 else lat
        var hb = rng.below(2) == 0
        var sr = rates[Int(rng.below(3))]
        var ch = UInt16(2) if rng.below(2) == 0 else UInt16(1)
        var fc = rng.below(3) == 0
        var pm = rng.below(4) == 0
        now += Int(d)
        var t = Instant(now)
        var ef: UInt64 = 0
        var el: UInt64 = 0
        var eh = False
        var esr = UInt32(0)
        var ech = UInt16(0)
        var efc = False
        var epm = False
        var er = String("")
        if k == 3:
            eh = hb
        if k == 7 or k == 14:
            el = lat
        if k == 8:
            ef = fw
        if k == 9:
            ef = frames
            el = lat
        if k == 10 or k == 12:
            el = lat0
        if k == 15:
            esr = sr
            ech = ch
            efc = fc
            epm = pm
        if k == 16:
            er = "unplugged"
        var kind = kind_of(k)
        var ev = Event(kind, t, ef, el, eh, esr, ech, efc, epm, er)
        var fx = step(phase, rate, ev)
        var items = fx.drain()
        print(
            "i=" + String(i)
            + " t=" + String(now)
            + " ev=" + names[k]
            + " | " + dump(phase)
            + " hA=" + String(phase.heard_at(t, rate))
            + " lA=" + String(phase.latency_at(t, rate))
            + " acc=" + String(phase.accepted_frames())
            + " | " + fx_str(items)
        )
