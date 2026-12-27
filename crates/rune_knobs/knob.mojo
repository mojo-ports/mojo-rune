# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import floor, isfinite, isnan
from std.utils.numerics import max_finite

@fieldwise_init
struct Knob(Copyable):
    var name: String
    var label: String
    var min: Float32
    var max: Float32
    var default: Float32
    var step: Float32
    var labels: List[String]
    var about: String
    var hints: List[String]

    @staticmethod
    def new(name: String, lo: Float32, hi: Float32, default: Float32) -> Knob:
        return Knob(name, "", lo, hi, default, 0.0, List[String](), "", List[String]())

    @staticmethod
    def choice(name: String, var labels: List[String], default: Int) -> Knob:
        var last = max(len(labels) - 1, 0)
        return Knob(name, "", 0.0, Float32(last), Float32(default), 1.0,
                    labels^, "", List[String]())

    def choice_index(self, v: Float32) -> Int:
        var last = max(len(self.labels) - 1, 0)
        if last == 0 or not isfinite(v) or not isfinite(self.min):
            return 0
        var distance = Float64(v) - Float64(self.min)
        var offset = floor(distance)
        if distance - offset >= 0.5:
            offset += 1.0
        if offset <= 0.0:
            return 0
        if offset >= Float64(last):
            return last
        return Int(offset)

    def choice_value(self, idx: Int) -> Float32:
        if not isfinite(self.min):
            return self.clamp(self.min)
        return self.min + Float32(min(max(idx, 0), max(len(self.labels) - 1, 0)))

    def bounds(self) -> Tuple[Float32, Float32]:
        if isnan(self.min) or isnan(self.max) or self.min >= self.max:
            var v = Float32(0.0)
            if isfinite(self.min):
                v = self.min
            elif isfinite(self.max):
                v = self.max
            elif isfinite(self.default):
                v = self.default
            return (v, v)
        var limit = max_finite[DType.float32]()
        return (min(max(self.min, -limit), limit), min(max(self.max, -limit), limit))

    def clamp(self, raw: Float32) -> Float32:
        var bounds = self.bounds()
        var lo = bounds[0]
        var hi = bounds[1]
        var value = raw
        if isnan(raw) or raw < lo:
            value = lo
        elif raw > hi:
            value = hi
        if isfinite(self.min) and self.step > 0.0 and isfinite(self.step):
            var lo64 = Float64(lo)
            var value64 = Float64(value)
            var step64 = Float64(self.step)
            var steps = (value64 - lo64) / step64
            var scale = max(abs(value64), abs(lo64))
            if steps < 4503599627370496.0 and scale / step64 < 4503599627370496.0:
                var whole = floor(steps)
                if steps - whole >= 0.5:
                    whole += 1.0
                var snapped = lo64 + whole * step64
                if isfinite(snapped):
                    if snapped < lo64:
                        return lo
                    if snapped > Float64(hi):
                        return hi
                    return Float32(snapped)
        return value
