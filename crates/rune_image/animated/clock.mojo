# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/animated/clock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-atlas animation clock gate and shared wall-clock extrapolation stamp (part 79.1).

`AnimClock` freezes animated playback while paused and absorbs the paused time on the first
timed sample after resume. `ClockStamp` remembers the clock's epoch when a controlled animation
painted; it reports "running" only while the clock is alive and still on that same even epoch.

Deviations (single-threaded port, thread rule 1):
- Rust `Arc<AtomicU64>` gate: the epoch lives in an `ArcPointer[UInt64]` inside `EpochCell`, and the
  clock holds the strong `Arc[EpochCell]`. `ClockStamp` holds a `Weak[EpochCell]` from rune_port_rt,
  so `upgrade()` fails exactly when the clock is gone, as with `Weak::upgrade`.
- Rust `Option<f64>` (`last_eff`) is a `has_last` flag next to `last_eff`.
- Rust `Phase` enum with payloads is a struct with a `tag` (0 Running, 1 Paused, 2 Resuming).
- Rust `f64::next_up` is `f64_next_up` (NaN and +inf unchanged, zero to the least subnormal).
"""

from std.math import isfinite, isnan, isinf
from std.memory import ArcPointer, bitcast

from rune_port_rt.arc import Arc, Weak


comptime MAX_GAP: Float64 = 0.25
"""Maximum wall-clock extrapolation gap in seconds (matches rune's `FrameClock::MAX_GAP`)."""


def f64_next_up(x: Float64) -> Float64:
    """Rust `f64::next_up` for the values the clock produces."""
    if isnan(x) or (isinf(x) and x > 0.0):
        return x
    if x == 0.0:
        return bitcast[DType.float64](UInt64(1))
    var bits = UInt64(x.to_bits())
    if x > 0.0:
        return bitcast[DType.float64](bits + 1)
    return bitcast[DType.float64](bits - 1)


@fieldwise_init
struct ClockSample(Copyable, ImplicitlyCopyable, Movable):
    """Rust `ClockSample`: a logical timestamp plus the anchors to convert deadlines back to raw time."""

    var eff: Float64
    var raw_anchor: Float64
    var eff_anchor: Float64
    var paused: Bool

    def to_raw(self, eff_deadline: Float64) -> Float64:
        """Raw clock time at which the effective clock reaches `eff_deadline`, nudged up one ulp
        when the round trip would land just short of the deadline."""
        var raw = self.raw_anchor + (eff_deadline - self.eff_anchor)
        if isfinite(raw) and self.eff_anchor + (raw - self.raw_anchor) < eff_deadline:
            raw = f64_next_up(raw)
        return raw


struct EpochCell(Copyable, ImplicitlyCopyable, Movable):
    """Shared epoch word: the strong target of `AnimClock`'s `Arc`, read through `Weak` stamps."""

    var cell: ArcPointer[UInt64]

    def __init__(out self, epoch: UInt64):
        self.cell = ArcPointer[UInt64](epoch)


struct ClockStamp(Copyable, Movable):
    """Rust `ClockStamp`: the gate and the even/odd epoch seen when a controlled animation painted."""

    var gate: Weak[EpochCell]
    var epoch: UInt64

    def __init__(out self, var gate: Weak[EpochCell], epoch: UInt64):
        self.gate = gate^
        self.epoch = epoch

    def __init__(out self, *, copy: Self):
        self.gate = copy.gate.copy()
        self.epoch = copy.epoch

    def is_running(mut self) -> Bool:
        """True while the clock is alive, its epoch is even (running), and it is still this epoch."""
        if self.epoch & 1 != 0:
            return False
        var live = self.gate.upgrade()
        if not live:
            return False
        return live.value().get().cell[] == self.epoch


@fieldwise_init
struct _Phase(Copyable, ImplicitlyCopyable, Movable):
    """Rust `Phase`: tag 0 `Running`, 1 `Paused`, 2 `Resuming`."""

    var tag: Int
    var raw_anchor: Float64
    var eff_anchor: Float64
    var last_eff: Float64
    var has_last: Bool
    var frozen_eff: Float64

    @staticmethod
    def running(raw_anchor: Float64, eff_anchor: Float64, last_eff: Float64, has_last: Bool) -> _Phase:
        return _Phase(0, raw_anchor, eff_anchor, last_eff, has_last, 0.0)

    @staticmethod
    def paused(frozen_eff: Float64) -> _Phase:
        return _Phase(1, 0.0, 0.0, 0.0, False, frozen_eff)

    @staticmethod
    def resuming(frozen_eff: Float64) -> _Phase:
        return _Phase(2, 0.0, 0.0, 0.0, False, frozen_eff)


struct AnimClock(Movable):
    """Rust `AnimClock`: per-atlas animation clock gate.

    `epoch` is even while running and odd while paused or resuming. `gate` is created lazily by
    the first `stamp()` and shared with the stamps through weak handles.
    """

    var phase: _Phase
    var epoch: UInt64
    var gate: Optional[Arc[EpochCell]]

    def __init__(out self):
        self.phase = _Phase.running(0.0, 0.0, 0.0, False)
        self.epoch = 0
        self.gate = None

    def is_paused(self) -> Bool:
        return self.phase.tag == 1

    def is_frozen(self) -> Bool:
        return self.phase.tag != 0

    def _bump_epoch(mut self):
        self.epoch = self.epoch + 1
        if self.gate:
            self.gate.value().get().cell[] = self.epoch

    def stamp(mut self) -> ClockStamp:
        """A stamp for the current epoch; creates the shared gate on first use."""
        var epoch = self.epoch
        if not self.gate:
            self.gate = Optional[Arc[EpochCell]](Arc[EpochCell](EpochCell(epoch)))
        var weak = self.gate.value().downgrade()
        return ClockStamp(weak^, epoch)

    def set_paused(mut self, paused: Bool) -> Bool:
        """Pauses or resumes. False when the request is already the current state."""
        var tag = self.phase.tag
        if tag == 0 and paused:
            var frozen = self.phase.last_eff if self.phase.has_last else 0.0
            self.phase = _Phase.paused(frozen)
            self._bump_epoch()
            return True
        if tag == 2 and paused:
            self.phase = _Phase.paused(self.phase.frozen_eff)
            return True
        if tag == 1 and not paused:
            self.phase = _Phase.resuming(self.phase.frozen_eff)
            return True
        return False

    def sample(mut self, now_in: Float64) -> ClockSample:
        """Logical time at raw time `now_in` (non-finite input counts as 0)."""
        var now = now_in if isfinite(now_in) else 0.0
        var tag = self.phase.tag
        if tag == 0:
            var raw_anchor = self.phase.raw_anchor
            var eff_anchor = self.phase.eff_anchor
            var eff = eff_anchor + (now - raw_anchor)
            self.phase.last_eff = eff
            self.phase.has_last = True
            return ClockSample(eff, raw_anchor, eff_anchor, False)
        if tag == 2:
            var eff = self.phase.frozen_eff
            self.phase = _Phase.running(now, eff, eff, True)
            self._bump_epoch()
            return ClockSample(eff, now, eff, False)
        var frozen = self.phase.frozen_eff
        return ClockSample(frozen, now, frozen, True)
