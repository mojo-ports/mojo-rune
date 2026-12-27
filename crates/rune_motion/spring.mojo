# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/spring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of rune-motion spring.rs (Spring, SpringPair); sampling is delegated to layer.mojo."""
from std.math import sqrt
from rune_motion.layer import Layer, Eps

comptime TAU: Float32 = 6.2831855


struct Spring(Copyable, ImplicitlyCopyable, Equatable):
    var duration: Float32
    var bounce: Float32

    def __init__(out self, duration: Float32, bounce: Float32):
        debug_assert(duration >= 1e-6 and duration < 1e4, "spring duration must be positive seconds")
        debug_assert(bounce > -1.0 and bounce < 1.0, "spring bounce must be in (-1, 1)")
        self.duration = duration
        self.bounce = bounce

    @staticmethod
    def NONE() -> Spring:
        """No motion: `Curve.Instant` when converted."""
        return Spring(1e-6, 0.0)

    def __eq__(self, other: Spring) -> Bool:
        return self.duration == other.duration and self.bounce == other.bounce

    @staticmethod
    def valid(duration: Float32, bounce: Float32) -> Bool:
        return duration >= 1e-6 and duration < 1e4 and bounce > -1.0 and bounce < 1.0

    @staticmethod
    def from_omega_zeta(omega: Float32, zeta: Float32) -> Spring:
        var bounce = (1.0 - zeta) if zeta <= 1.0 else (1.0 / zeta - 1.0)
        bounce = min(max(bounce, -0.999), 0.999)
        return Spring(TAU / omega, bounce)

    @staticmethod
    def from_response(response: Float32, damping_fraction: Float32) -> Spring:
        return Spring.from_omega_zeta(TAU / response, damping_fraction)

    @staticmethod
    def from_stiffness_damping(stiffness: Float32, damping: Float32, mass: Float32) -> Spring:
        var k = stiffness.cast[DType.float64]()
        var c = damping.cast[DType.float64]()
        var m = mass.cast[DType.float64]()
        var omega = sqrt(k / m).cast[DType.float32]()
        var zeta = (c / (2.0 * sqrt(k * m))).cast[DType.float32]()
        return Spring.from_omega_zeta(omega, zeta)

    @staticmethod
    def from_motion(visual_duration: Float32, bounce: Float32) -> Spring:
        return Spring(visual_duration * 1.2, bounce)

    # Presets (rune: SMOOTH / SNAPPY / BOUNCY).
    @staticmethod
    def smooth(duration: Float32 = 0.5, extra: Float32 = 0.0) -> Spring:
        return Spring(duration, extra)

    @staticmethod
    def snappy(duration: Float32 = 0.5, extra: Float32 = 0.0) -> Spring:
        return Spring(duration, 0.15 + extra)

    @staticmethod
    def bouncy(duration: Float32 = 0.5, extra: Float32 = 0.0) -> Spring:
        return Spring(duration, 0.3 + extra)

    @staticmethod
    def interactive() -> Spring:
        return Spring.from_response(0.15, 0.86)

    def motion_visual_duration(self) -> Float32:
        return self.duration / 1.2

    def omega(self) -> Float32:
        return TAU / self.duration

    def zeta(self) -> Float32:
        return (1.0 - self.bounce) if self.bounce >= 0.0 else 1.0 / (1.0 + self.bounce)

    def stiffness(self) -> Float32:
        var w = self.omega()
        return w * w

    def damping(self) -> Float32:
        return 2.0 * self.zeta() * self.omega()

    def with_duration(self, duration: Float32) -> Spring:
        return Spring(duration, self.bounce)

    def sample(self, x0: Float32, v0: Float32, target: Float32, t: Float32) -> Tuple[Float32, Float32]:
        """Position and velocity at time `t` for a spring released at x0 with velocity v0."""
        var layer = Layer.spring_unbounded(self.omega(), self.zeta(), 0.0, x0 - target, v0)
        var pv = layer.sample(t.cast[DType.float64]())
        return (target + pv[0], pv[1])

    def settling_duration(self, epsilon: Float32) -> Float32:
        return self.settling_duration_from(0.0, 0.0, 1.0, epsilon)

    def settling_duration_from(self, frm: Float32, velocity: Float32, target: Float32, epsilon: Float32) -> Float32:
        var layer = Layer.spring(self.omega(), self.zeta(), 0.0, frm - target, velocity, Eps(epsilon, epsilon * 10.0))
        return max(layer.end, 0.0).cast[DType.float32]()


@fieldwise_init
struct SpringPair(Copyable, ImplicitlyCopyable):
    """An enter/exit pair. Exits run 10-25 % shorter."""
    var enter: Spring
    var exit: Spring

    @staticmethod
    def NONE() -> SpringPair:
        return SpringPair(Spring.NONE(), Spring.NONE())

    @staticmethod
    def with_exit_ratio(enter: Spring, ratio: Float32) -> SpringPair:
        return SpringPair(enter, Spring(enter.duration * ratio, enter.bounce * 0.5))
