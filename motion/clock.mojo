# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/clock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One animation clock for everything: tracks, presence, choreography and traces read it.

Deviations: Rust panics (`ManualClock::new` with a bad rate, `Clock::step` on a display clock) are
raised `Error`s; `Source::Host { anchor }` is `is_host` + `has_anchor` + `anchor`.
"""
from std.math import isfinite


struct Clock(Copyable, ImplicitlyCopyable):
    var base: Float64
    var is_host: Bool
    var has_anchor: Bool
    var anchor: Float64
    var hz: Float64
    var _scale: Float64
    var paused: Bool
    var frame_n: UInt64
    var _now: Float64

    def __init__(out self):
        """`Clock::display()`."""
        self.base = 0.0
        self.is_host = True
        self.has_anchor = False
        self.anchor = 0.0
        self.hz = 0.0
        self._scale = 1.0
        self.paused = False
        self.frame_n = 0
        self._now = 0.0

    @staticmethod
    def display() -> Clock:
        return Clock()

    @staticmethod
    def manual(hz: Float64) raises -> Clock:
        return ManualClock.new(hz).to_clock()

    def time_at(self, host: Float64) -> Float64:
        """Animation time for a host timestamp, without advancing."""
        if self.is_host and self.has_anchor and not self.paused:
            if not isfinite(host):
                return self._now
            var t = self.base + (host - self.anchor) * self._scale
            if isfinite(t):
                return t
            return self._now
        return self.base

    def frame(mut self, host: Float64) -> Float64:
        """Advances to the frame presented at host time `host` and returns tau."""
        if not isfinite(host):
            return self._now
        if self.is_host and not self.has_anchor:
            self.has_anchor = True
            self.anchor = host
        self._now = self.time_at(host)
        self.frame_n += 1
        return self._now

    def step(mut self) raises -> Float64:
        """Manual mode: one frame. Raises on a display clock."""
        if self.is_host:
            raise Error("Clock::step called on a display clock; use Clock::frame(host) for display clocks or ManualClock::new(hz) for manual stepping")
        self.frame_n += 1
        if not self.paused:
            self.base += self._scale / self.hz
        self._now = self.base
        return self._now

    def seek(mut self, t: Float64):
        if not isfinite(t):
            return
        self.base = t
        self._now = t
        if self.is_host:
            self.has_anchor = False

    def set_scale(mut self, scale: Float64, host: Float64):
        """Slow motion or fast-forward, clamped to [0.02, 4]. Re-anchors at `host`."""
        if (not isfinite(scale)) or (not isfinite(host)):
            return
        if self.is_host and self.has_anchor:
            self.base = self.time_at(host)
            self.anchor = host
        self._scale = min(max(scale, 0.02), 4.0)

    def pause(mut self, host: Float64):
        if not self.paused:
            self.base = self.time_at(host) if isfinite(host) else self._now
            self.paused = True

    def resume(mut self, host: Float64):
        if not self.paused:
            return
        if self.is_host:
            if not isfinite(host):
                return
            self.has_anchor = True
            self.anchor = host
        self.paused = False

    def now(self) -> Float64:
        return self._now

    def scale(self) -> Float64:
        return self._scale

    def is_paused(self) -> Bool:
        return self.paused

    def frame_count(self) -> UInt64:
        return self.frame_n

    def frame_interval(self) -> Optional[Float64]:
        if not self.is_host:
            return Optional[Float64](1.0 / self.hz)
        return Optional[Float64]()


struct ManualClock(Copyable, ImplicitlyCopyable):
    """A manually stepped animation clock for deterministic tests and offline renders."""
    var base: Float64
    var hz: Float64
    var _scale: Float64
    var paused: Bool
    var frame_n: UInt64
    var _now: Float64

    def __init__(out self, hz: Float64):
        self.base = 0.0
        self.hz = hz
        self._scale = 1.0
        self.paused = False
        self.frame_n = 0
        self._now = 0.0

    @staticmethod
    def new(hz: Float64) raises -> ManualClock:
        if (not isfinite(hz)) or hz <= 0.0:
            raise Error("ManualClock::new requires a finite positive frame rate")
        return ManualClock(hz)

    def step(mut self) -> Float64:
        self.frame_n += 1
        if not self.paused:
            self.base += self._scale / self.hz
        self._now = self.base
        return self._now

    def seek(mut self, t: Float64):
        if not isfinite(t):
            return
        self.base = t
        self._now = t

    def set_scale(mut self, scale: Float64):
        if not isfinite(scale):
            return
        self._scale = min(max(scale, 0.02), 4.0)

    def pause(mut self):
        self.paused = True

    def resume(mut self):
        self.paused = False

    def now(self) -> Float64:
        return self._now

    def scale(self) -> Float64:
        return self._scale

    def is_paused(self) -> Bool:
        return self.paused

    def frame_count(self) -> UInt64:
        return self.frame_n

    def frame_interval(self) -> Float64:
        return 1.0 / self.hz

    def to_clock(self) -> Clock:
        var c = Clock()
        c.base = self.base
        c.is_host = False
        c.hz = self.hz
        c._scale = self._scale
        c.paused = self.paused
        c.frame_n = self.frame_n
        c._now = self._now
        return c
