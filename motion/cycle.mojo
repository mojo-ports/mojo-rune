# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/cycle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wall-clock opacity curve used by `LoopSpec::cycle`.

`stops` is an owned `List` of `(loop fraction, opacity)` pairs instead of a `&'static` slice.
"""
from std.math import isfinite, floor

comptime CYCLE_DISPLAY_RATE: Float32 = 0.0


struct Cycle(Copyable):
    var period: Float32
    var phase: Float32
    var stops: List[Tuple[Float32, Float32]]
    var still: Float32
    var fps: Float32

    def __init__(out self, period: Float32, phase: Float32, var stops: List[Tuple[Float32, Float32]], still: Float32, fps: Float32):
        self.period = period
        self.phase = phase
        self.stops = stops^
        self.still = still
        self.fps = fps

    def frame_interval(self) -> Optional[Float64]:
        if isfinite(self.fps) and self.fps > 0.0:
            return Optional[Float64](1.0 / Float64(max(self.fps, Float32(1.0))))
        return Optional[Float64]()

    def sample(self, t: Float64) -> Float32:
        var fallback = self.still if isfinite(self.still) else Float32(1.0)
        if (not isfinite(t)) or (not isfinite(self.period)) or self.period <= 0.0 or (not isfinite(self.phase)):
            return fallback
        var raw = t / Float64(self.period) - Float64(self.phase)
        if not isfinite(raw):
            return fallback
        var x = Float32(raw - floor(raw))  # rem_euclid(1.0)
        ref s = self.stops
        var k = -1
        for i in range(len(s)):
            if s[i][0] >= x:
                k = i
                break
        if k < 0:
            if len(s) == 0:
                return 1.0
            var last = s[len(s) - 1][1]
            return last if isfinite(last) else fallback
        if k == 0:
            return s[0][1] if isfinite(s[0][1]) else fallback
        var x0 = s[k - 1][0]
        var v0 = s[k - 1][1]
        var x1 = s[k][0]
        var v1 = s[k][1]
        if (not isfinite(x0)) or (not isfinite(x1)) or (not isfinite(v0)) or (not isfinite(v1)):
            return fallback
        var dx = max(x1 - x0, Float32(1e-6))
        if dx <= 0.0 or not isfinite(dx):
            return v1
        var y = v0 + (v1 - v0) * (x - x0) / dx
        return y if isfinite(y) else v1
