# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/touch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Touch input-to-encode and encode-to-present latency tracker.

Deviations: Instants/Durations are `Int` ns; u64/u32 are `Int`; `Option<Duration>` is
`Optional[Int]`; `TouchState` (Idle/Pending/LatchedNone/Latched) is a struct with a `kind` tag
plus `batch` (Pending's batch or Latched's `latched`), `next`/`has_next`; `std::mem::take` in
on_skipped is written as read-then-reset.
"""
from rune_present.encoded_types import FrameOutcome, FrameSkip

comptime MAX_EVENT_DISPATCH_SKEW_NS: Int = 60_000_000_000

comptime IDLE: Int = 0
comptime PENDING: Int = 1
comptime LATCHED_NONE: Int = 2
comptime LATCHED: Int = 3


@fieldwise_init
struct TouchEncodeSample(Copyable, ImplicitlyCopyable):
    var event_to_dispatch: Optional[Int]
    var dispatch_to_encode: Optional[Int]

    def __init__(out self):
        self.event_to_dispatch = Optional[Int]()
        self.dispatch_to_encode = Optional[Int]()


@fieldwise_init
struct TouchEncodedTiming(Copyable, ImplicitlyCopyable):
    var seq: Int
    var outcome: FrameOutcome
    var skipped: Optional[FrameSkip]
    var sample_count: Int
    var earliest: TouchEncodeSample
    var latest: TouchEncodeSample


enum TouchPresentStatus(Copyable, ImplicitlyCopyable, Equatable):
    case Presented
    case Discarded
    case Unavailable


@fieldwise_init
struct TouchPresentTiming(Copyable, ImplicitlyCopyable):
    var seq: Int
    var status: TouchPresentStatus
    var sample_count: Int
    var encode_to_present: Optional[Int]
    var earliest_event_to_present: Optional[Int]
    var latest_event_to_present: Optional[Int]

    @staticmethod
    def discarded(seq: Int, sample_count: Int) -> TouchPresentTiming:
        return TouchPresentTiming(seq, TouchPresentStatus.Discarded, sample_count, Optional[Int](), Optional[Int](), Optional[Int]())

    @staticmethod
    def unavailable(seq: Int, sample_count: Int) -> TouchPresentTiming:
        return TouchPresentTiming(seq, TouchPresentStatus.Unavailable, sample_count, Optional[Int](), Optional[Int](), Optional[Int]())

    def __eq__(self, o: TouchPresentTiming) -> Bool:
        return (
            self.seq == o.seq and self.status == o.status and self.sample_count == o.sample_count
            and _oeq(self.encode_to_present, o.encode_to_present)
            and _oeq(self.earliest_event_to_present, o.earliest_event_to_present)
            and _oeq(self.latest_event_to_present, o.latest_event_to_present)
        )


def _oeq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return a.value() == b.value()
    return True


def _since(now_ns: Int, earlier: Optional[Int]) -> Optional[Int]:
    """`earlier.and_then(|x| now_ns.checked_sub(x))`."""
    if earlier and now_ns >= earlier.value():
        return Optional[Int](now_ns - earlier.value())
    return Optional[Int]()


@fieldwise_init
struct PendingTouchPresent(Copyable, ImplicitlyCopyable):
    var seq: Int
    var gate_epoch: Int
    var sample_count: Int
    var encode_mono_ns: Optional[Int]
    var earliest_event_mono_ns: Optional[Int]
    var latest_event_mono_ns: Optional[Int]

    def into_presented(self, actual_present_ns: Int) -> TouchPresentTiming:
        return TouchPresentTiming(
            self.seq, TouchPresentStatus.Presented, self.sample_count,
            _since(actual_present_ns, self.encode_mono_ns),
            _since(actual_present_ns, self.earliest_event_mono_ns),
            _since(actual_present_ns, self.latest_event_mono_ns),
        )

    def into_discarded(self) -> TouchPresentTiming:
        return TouchPresentTiming.discarded(self.seq, self.sample_count)

    def into_unavailable(self) -> TouchPresentTiming:
        return TouchPresentTiming.unavailable(self.seq, self.sample_count)


@fieldwise_init
struct ResolvedTouchPresent(Copyable, ImplicitlyCopyable):
    var gate_epoch: Int
    var timing: TouchPresentTiming


@fieldwise_init
struct DrawnTouchTiming(Copyable, ImplicitlyCopyable):
    var encoded: TouchEncodedTiming
    var pending: PendingTouchPresent


def past_instant_to_mono_ns(sample: Int, now: Int, now_mono_ns: Int) -> Optional[Int]:
    if sample > now:
        return Optional[Int]()
    var delta = now - sample
    if now_mono_ns < delta:
        return Optional[Int]()
    return Optional[Int](now_mono_ns - delta)


@fieldwise_init
struct TouchAnchor(Copyable, ImplicitlyCopyable):
    var event_mono_ns: Optional[Int]
    var dispatch_at: Int
    var dispatch_mono_ns: Int

    @staticmethod
    def new(event_time_ns: Int, dispatch_at: Int, dispatch_mono_ns: Int) -> TouchAnchor:
        var ev = Optional[Int]()
        if event_time_ns > 0 and event_time_ns <= dispatch_mono_ns and dispatch_mono_ns - event_time_ns <= MAX_EVENT_DISPATCH_SKEW_NS:
            ev = Optional[Int](event_time_ns)
        return TouchAnchor(ev, dispatch_at, dispatch_mono_ns)

    def to_encode_sample(self, encode_at: Optional[Int], encode_mono_ns: Optional[Int]) -> TouchEncodeSample:
        var e2d = Optional[Int]()
        if self.event_mono_ns:
            e2d = Optional[Int](self.dispatch_mono_ns - self.event_mono_ns.value())
        var d2e = Optional[Int]()
        if encode_mono_ns:
            if encode_mono_ns.value() >= self.dispatch_mono_ns:
                d2e = Optional[Int](encode_mono_ns.value() - self.dispatch_mono_ns)
        elif encode_at:
            if encode_at.value() >= self.dispatch_at:
                d2e = Optional[Int](encode_at.value() - self.dispatch_at)
        return TouchEncodeSample(e2d, d2e)


def pick_earliest(current: TouchAnchor, candidate: TouchAnchor) -> TouchAnchor:
    if current.event_mono_ns and candidate.event_mono_ns:
        if candidate.event_mono_ns.value() < current.event_mono_ns.value():
            return candidate
        return current
    if (not current.event_mono_ns) and candidate.event_mono_ns:
        return candidate
    return current


def pick_latest(current: TouchAnchor, candidate: TouchAnchor) -> TouchAnchor:
    if current.event_mono_ns and candidate.event_mono_ns:
        if candidate.event_mono_ns.value() >= current.event_mono_ns.value():
            return candidate
        return current
    if current.event_mono_ns:
        return current
    return candidate


def _sat32(a: Int, b: Int) -> Int:
    var s = a + b
    return 4294967295 if s > 4294967295 else s


@fieldwise_init
struct TouchBatch(Copyable, ImplicitlyCopyable):
    var earliest: TouchAnchor
    var latest: TouchAnchor
    var sample_count: Int

    @staticmethod
    def single(a: TouchAnchor) -> TouchBatch:
        return TouchBatch(a, a, 1)

    def push(mut self, a: TouchAnchor):
        self.sample_count = _sat32(self.sample_count, 1)
        self.earliest = pick_earliest(self.earliest, a)
        self.latest = pick_latest(self.latest, a)

    def merge(self, later: TouchBatch) -> TouchBatch:
        var b = self
        b.sample_count = _sat32(b.sample_count, later.sample_count)
        b.earliest = pick_earliest(b.earliest, later.earliest)
        b.latest = pick_latest(b.latest, later.latest)
        return b

    def into_encoded(self, seq: Int, outcome: FrameOutcome, skipped: Optional[FrameSkip], encode_at: Optional[Int], encode_mono_ns: Optional[Int]) -> TouchEncodedTiming:
        return TouchEncodedTiming(
            seq, outcome, skipped, self.sample_count,
            self.earliest.to_encode_sample(encode_at, encode_mono_ns),
            self.latest.to_encode_sample(encode_at, encode_mono_ns),
        )


struct TouchLatencyTracker(Copyable):
    var kind: Int
    var batch: TouchBatch  # Pending(batch) or Latched { latched }
    var has_next: Bool
    var next: TouchBatch
    var has_epoch: Bool
    var epoch: Int

    def __init__(out self):
        var a = TouchAnchor(Optional[Int](), 0, 0)
        self.kind = IDLE
        self.batch = TouchBatch(a, a, 0)
        self.has_next = False
        self.next = TouchBatch(a, a, 0)
        self.has_epoch = False
        self.epoch = 0

    def is_idle(self) -> Bool:
        return self.kind == IDLE

    def would_emit_drawn(self, gate_epoch: Int) -> Bool:
        return self.has_epoch and self.epoch == gate_epoch and (self.kind == PENDING or self.kind == LATCHED)

    def _set_idle(mut self):
        self.kind = IDLE
        self.has_next = False

    def clear(mut self):
        self._set_idle()
        self.has_epoch = False

    def clear_unlatched(mut self):
        if self.kind == IDLE or self.kind == PENDING:
            self._set_idle()
        else:
            self.has_next = False

    def _sync_epoch(mut self, gate_epoch: Int):
        if not (self.has_epoch and self.epoch == gate_epoch):
            self._set_idle()
            self.has_epoch = True
            self.epoch = gate_epoch

    def on_touch(mut self, gate_epoch: Int, event_time_ns: Int, dispatch_at: Int, dispatch_mono_ns: Int):
        self._sync_epoch(gate_epoch)
        var anchor = TouchAnchor.new(event_time_ns, dispatch_at, dispatch_mono_ns)
        if self.kind == IDLE:
            self.kind = PENDING
            self.batch = TouchBatch.single(anchor)
        elif self.kind == PENDING:
            self.batch.push(anchor)
        else:
            if self.has_next:
                self.next.push(anchor)
            else:
                self.next = TouchBatch.single(anchor)
                self.has_next = True

    def on_runtime_latch(mut self, gate_epoch: Int):
        self._sync_epoch(gate_epoch)
        if self.kind == IDLE:
            self.kind = LATCHED_NONE
            self.has_next = False
        elif self.kind == PENDING:
            self.kind = LATCHED
            self.has_next = False
        elif self.kind == LATCHED_NONE:
            if self.has_next:
                self.batch = self.next
                self.kind = LATCHED
                self.has_next = False
        else:
            if self.has_next:
                self.batch = self.batch.merge(self.next)
            self.has_next = False

    def _take_latched(mut self, gate_epoch: Int) -> Optional[TouchBatch]:
        self._sync_epoch(gate_epoch)
        if self.kind == IDLE:
            return Optional[TouchBatch]()
        var latched = Optional[TouchBatch]()
        var nxt = Optional[TouchBatch]()
        if self.kind == PENDING:
            latched = Optional[TouchBatch](self.batch)
        elif self.kind == LATCHED_NONE:
            if self.has_next:
                nxt = Optional[TouchBatch](self.next)
        else:
            latched = Optional[TouchBatch](self.batch)
            if self.has_next:
                nxt = Optional[TouchBatch](self.next)
        if nxt:
            self.kind = PENDING
            self.batch = nxt.value()
        else:
            self.kind = IDLE
        self.has_next = False
        return latched

    def on_drawn(mut self, gate_epoch: Int, seq: Int, encode_at: Int, now: Int, now_mono_ns: Int) -> Optional[DrawnTouchTiming]:
        var b = self._take_latched(gate_epoch)
        if not b:
            return Optional[DrawnTouchTiming]()
        var batch = b.value()
        var encode_mono_ns = past_instant_to_mono_ns(encode_at, now, now_mono_ns)
        var encoded = batch.into_encoded(seq, FrameOutcome.Drawn, Optional[FrameSkip](), Optional[Int](encode_at), encode_mono_ns)
        var pending = PendingTouchPresent(
            seq, gate_epoch, batch.sample_count, encode_mono_ns,
            batch.earliest.event_mono_ns, batch.latest.event_mono_ns,
        )
        return Optional[DrawnTouchTiming](DrawnTouchTiming(encoded, pending))

    def on_unchanged(mut self, gate_epoch: Int, seq: Int) -> Optional[TouchEncodedTiming]:
        var b = self._take_latched(gate_epoch)
        if not b:
            return Optional[TouchEncodedTiming]()
        return Optional[TouchEncodedTiming](
            b.value().into_encoded(seq, FrameOutcome.Unchanged, Optional[FrameSkip](), Optional[Int](), Optional[Int]())
        )

    def on_skipped(mut self, gate_epoch: Int, seq: Int, reason: FrameSkip) -> Optional[TouchEncodedTiming]:
        self._sync_epoch(gate_epoch)
        var kind = self.kind
        var has_next = self.has_next
        var retired: TouchBatch
        if kind == IDLE or (kind == LATCHED_NONE and not has_next):
            self._set_idle()
            return Optional[TouchEncodedTiming]()
        elif kind == PENDING:
            retired = self.batch
        elif kind == LATCHED_NONE:
            retired = self.next
        else:
            retired = self.batch.merge(self.next) if has_next else self.batch
        self._set_idle()
        return Optional[TouchEncodedTiming](
            retired.into_encoded(seq, FrameOutcome.Skipped, Optional[FrameSkip](reason), Optional[Int](), Optional[Int]())
        )
