# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/rate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sampling frequency configuration for animated vector graphics.

Deviation: `Hash` is `__hash__` over the fps bits.
"""
from std.math import isfinite
from std.hash import Hasher
from std.memory import bitcast
from rune_motion.cycle import CYCLE_DISPLAY_RATE

comptime DEFAULT_ICON_FPS: Float32 = 30.0


@fieldwise_init
struct AnimRate(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    var _fps: Float32

    @staticmethod
    def DISPLAY_RATE() -> AnimRate:
        return AnimRate(CYCLE_DISPLAY_RATE)

    @staticmethod
    def ICON_DEFAULT() -> AnimRate:
        return AnimRate(DEFAULT_ICON_FPS)

    @staticmethod
    def from_fps(fps: Float32) -> AnimRate:
        if isfinite(fps) and fps > 0.0:
            return AnimRate(Float32(1.0) if fps < 1.0 else fps)
        return AnimRate.DISPLAY_RATE()

    def fps(self) -> Float32:
        return self._fps

    def is_display_rate(self) -> Bool:
        return self._fps == CYCLE_DISPLAY_RATE

    def step_secs(self) -> Optional[Float64]:
        if self._fps == CYCLE_DISPLAY_RATE:
            return Optional[Float64]()
        return Optional[Float64](1.0 / Float64(self._fps))

    def __eq__(self, o: Self) -> Bool:
        return bitcast[DType.uint32](self._fps) == bitcast[DType.uint32](o._fps)

    def __hash__[H: Hasher](self, mut hasher: H):
        bitcast[DType.uint32](self._fps).__hash__(hasher)
