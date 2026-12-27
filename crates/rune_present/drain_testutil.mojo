# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/pacing/drain_tests.rs (SimFifo and helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic model of a display-synced `CAMetalLayer` FIFO + `CVDisplayLink` used by the drain tests."""
from rune_present.drain import *
from rune_present.display_link import *
from rune_core.pacing_time import saturating_duration_since

comptime PERIOD_60: Int = 1_000_000_000 // 60
comptime PERIOD_120: Int = 1_000_000_000 // 120
comptime STEADY_JITTER: Int = 100_000
comptime T0: Int = 1_000_000_000_000


def ms(n: Int) -> Int:
    return n * 1_000_000


def is_pending(p: DrainPhase) -> Bool:
    match p:
        case DrainPhase.PendingSkip(_, _):
            return True
        case _:
            return False


def is_probe(p: DrainPhase) -> Bool:
    return p.is_awaiting_probe()


def probe_after_seq(p: DrainPhase) -> Int:
    match p:
        case DrainPhase.AwaitingProbe(a, _, _):
            return Int(a)
        case _:
            return -1


def pending_next_cooldown(p: DrainPhase) -> Int:
    match p:
        case DrainPhase.PendingSkip(_, n):
            return n
        case _:
            return -1


def is_monitoring_late0(p: DrainPhase) -> Bool:
    match p:
        case DrainPhase.Monitoring(c, _, _):
            return c == 0
        case _:
            return False


def mon_cooldown_left(p: DrainPhase) -> Int:
    match p:
        case DrainPhase.Monitoring(_, c, _):
            return c
        case _:
            return -1


struct SimFifo(Copyable):
    var t0: Int
    var period: Int
    var lead_refreshes: Int
    var frame_latency: Int
    var core: DisplayLinkCore
    var next_seq: Int
    var last_claimed_vsync: Int
    var fifo_seq: List[Int]
    var fifo_target: List[Int]
    var fifo_show: List[Int]
    var fifo_head: Int
    var lag_seq: List[Int]
    var lag_val: List[Int]
    var draws: Int
    var skips: Int
    var skip_ticks: List[Int]
    var static_offset: Int

    def __init__(out self, period: Int, lead_refreshes: Int, frame_latency: Int):
        self.t0 = T0
        self.period = period
        self.lead_refreshes = lead_refreshes
        self.frame_latency = frame_latency
        self.core = DisplayLinkCore(period)
        _ = self.core.start()
        self.next_seq = 1
        self.last_claimed_vsync = 0
        self.fifo_seq = List[Int]()
        self.fifo_target = List[Int]()
        self.fifo_show = List[Int]()
        self.fifo_head = 0
        self.lag_seq = List[Int]()
        self.lag_val = List[Int]()
        self.draws = 0
        self.skips = 0
        self.skip_ticks = List[Int]()
        self.static_offset = 0

    def vsync_time(self, idx: Int) -> Int:
        return self.t0 + self.period * idx

    def retire_up_to(mut self, now_vsync: Int):
        while self.fifo_head < len(self.fifo_seq):
            var i = self.fifo_head
            if self.fifo_show[i] > now_vsync:
                break
            self.fifo_head += 1
            var shown = self.vsync_time(self.fifo_show[i]) + self.static_offset + STEADY_JITTER
            var lag = saturating_duration_since(shown, self.fifo_target[i])
            self.lag_seq.append(self.fifo_seq[i])
            self.lag_val.append(lag)
            self.core.note_presented_drawable(UInt64(self.fifo_seq[i]), Optional[Int](shown))

    def step_tick(mut self, k: Int, acquire_wait: Int, cpu_work: Int, extra_queue_depth: Int) -> Bool:
        self.retire_up_to(k)
        var now = self.vsync_time(k)
        var target_vsync = k + self.lead_refreshes
        var target = self.vsync_time(target_vsync)
        var opp = self.core.claim(Optional[Int](target), now)
        match opp:
            case Opportunity.Tick(claimed_target):
                assert claimed_target == target
                var submitted = now + acquire_wait + cpu_work
                var seq = self.next_seq
                self.next_seq += 1
                var earliest = target_vsync + extra_queue_depth
                var max_vsync = target_vsync + self.frame_latency + extra_queue_depth
                var show_vsync = min(max(earliest, self.last_claimed_vsync + 1), max_vsync)
                self.last_claimed_vsync = show_vsync
                self.fifo_seq.append(seq)
                self.fifo_target.append(target)
                self.fifo_show.append(show_vsync)
                self.core.presented(submitted)
                self.core.note_submitted(UInt64(seq), target, cpu_work)
                self.draws += 1
                return True
            case Opportunity.Wait():
                self.skips += 1
                self.skip_ticks.append(k)
                return False
            case Opportunity.Now() | Opportunity.UrgentNow():
                self.draws += 1
                return True

    def current_queue_depth(self, k: Int) -> Int:
        var target_vsync = k + self.lead_refreshes
        return max(self.last_claimed_vsync - target_vsync, 0)

    def flush(mut self, final_vsync: Int):
        self.retire_up_to(final_vsync + 16)


def step_drain(mut d: PresentDrain, t0: Int, mut seq: Int, cpu: Int, lag: Optional[Int], interval: Optional[Int]):
    var target = t0 + PERIOD_120 * seq
    d.record_submitted_with_interval(UInt64(seq), target, cpu, PERIOD_120, interval)
    var pa = Optional[Int]()
    if lag:
        pa = Optional[Int](target + lag.value())
    d.record_presented(UInt64(seq), pa, PERIOD_120)
    seq += 1


def drain_tick(mut d: PresentDrain, t0: Int, seq: Int) -> TickDecision:
    var last = t0 + PERIOD_120 * (seq - 1)
    return d.on_tick_opportunity(Optional[Int](last), last + PERIOD_120, PERIOD_120, False, False)
