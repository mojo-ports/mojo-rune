# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/player.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of `player.rs` (78.4): `VectorStep` and `VectorPlayer`, the renderer-agnostic playback driver
for a retained `VectorScene`.

Deviations:
- `Arc<VectorScene>` is stored by value (`VectorScene` is `Copyable`); `set_scene` replaces it.
- `Option<(f64, bool)>` and `Option<f64>` fields are split into `has_*` flags plus values.
- `step_with_progress` takes the `LiveStore` that owns the `Live` handle as an explicit argument.
- `sample_into`, `sample_into_in`, `sync_live_shape*` take and return the `Shape` (see
  `VectorScene.sample_into_at`). `sync_live_shape*` recycles `LiveShape.take_spare()` and stores with
  `LiveShape.set()`; `LiveShape.update` has no Mojo counterpart.
- `Shape` values are returned, not written through `&mut`.
"""
from std.math import isfinite

from rune_core.live import Live
from rune_core.live_store import LiveStore
from rune_motion.playback import AnimLoop, AnimPlayback, PlaybackClock
from rune_motion.rate import AnimRate
from rune_shape.live import LiveShape
from rune_shape.shape import Shape
from rune_vector.scene import VectorFit, VectorScene
from rune_vector.track import TrackActivity

comptime EPS: Float64 = 1e-9


@fieldwise_init
struct VectorStep(Copyable, ImplicitlyCopyable):
    """Result of advancing a `VectorPlayer` to a runtime timestamp."""

    var sample_t: Float64
    var hold_end: Bool
    var advancing: Bool
    var changed: Bool
    var velocity: Float64
    var next_wake_at: Optional[Float64]


def _step(sample_t: Float64, hold_end: Bool, changed: Bool, velocity: Float64, wake: Optional[Float64]) -> VectorStep:
    """A step at `(sample_t, hold_end)`; velocity is kept only while a wake is due (`VectorStep::new`)."""
    var advancing = Bool(wake)
    return VectorStep(
        sample_t,
        hold_end,
        advancing,
        changed,
        velocity if advancing else Float64(0.0),
        wake,
    )


struct VectorPlayer(Copyable):
    """Stateful playback driver pairing a `VectorScene` with `AnimPlayback`, `AnimRate`, visibility
    gating, reduced-motion handling, flat-hold idle sleep, and `LiveShape` synchronization."""

    var scene: VectorScene
    var playback: AnimPlayback
    var rate: AnimRate
    var clock: PlaybackClock
    var last_playback: AnimPlayback
    var has_sampled: Bool
    var sampled_t: Float64
    var sampled_hold: Bool
    var has_sample_wall: Bool
    var last_sample_wall_t: Float64
    var last_wall_t: Float64
    var rev: UInt64

    def __init__(out self, var scene: VectorScene):
        self.scene = scene^
        self.playback = AnimPlayback.AUTO()
        self.rate = AnimRate.DISPLAY_RATE()
        self.clock = PlaybackClock()
        self.last_playback = AnimPlayback.AUTO()
        self.has_sampled = False
        self.sampled_t = 0.0
        self.sampled_hold = False
        self.has_sample_wall = False
        self.last_sample_wall_t = 0.0
        self.last_wall_t = 0.0
        self.rev = 0

    def with_playback(var self, playback: AnimPlayback) -> VectorPlayer:
        self.playback = playback
        return self^

    def with_rate(var self, rate: AnimRate) -> VectorPlayer:
        self.rate = rate
        return self^

    def with_fps(var self, fps: Float32) -> VectorPlayer:
        return self^.with_rate(AnimRate.from_fps(fps))

    def get_scene(self) -> VectorScene:
        return self.scene.copy()

    def set_scene(mut self, var scene: VectorScene):
        """Replaces the scene and invalidates the cached sample (playback cursor is kept)."""
        self.scene = scene^
        self.invalidate()

    def get_playback(self) -> AnimPlayback:
        return self.playback

    def set_playback(mut self, playback: AnimPlayback):
        """Changes playback without jumping the clip cursor."""
        self.playback = playback

    def get_rate(self) -> AnimRate:
        return self.rate

    def set_rate(mut self, rate: AnimRate):
        self.rate = rate

    def set_fps(mut self, fps: Float32):
        self.rate = AnimRate.from_fps(fps)

    def position(self) -> Float64:
        """Sampled clip timestamp in seconds (`0.0` before the first visible step)."""
        return self.sampled_t if self.has_sampled else Float64(0.0)

    def hold_end(self) -> Bool:
        return self.has_sampled and self.sampled_hold

    def revision(self) -> UInt64:
        return self.rev

    def invalidate(mut self):
        """Forces the next visible step to report `changed = True`."""
        self.has_sampled = False
        self.has_sample_wall = False

    def step(mut self, now: Float64, reduced_motion: Bool, visible: Bool) -> VectorStep:
        var pb = self.playback
        return self.step_with_playback(pb, now, reduced_motion, visible)

    def step_with_progress(
        mut self, store: LiveStore, progress: Live, now: Float64, reduced_motion: Bool, visible: Bool
    ) -> VectorStep:
        """Like `step`, overriding playback with the normalized progress read from a `Live[Float32]`.
        Honored even under reduced motion; the stored playback is not changed."""
        var override_pb = AnimPlayback.progress(progress.get_f32(store))
        return self.step_with_playback(override_pb, now, reduced_motion, visible)

    def step_with_playback(
        mut self, playback: AnimPlayback, now_in: Float64, reduced: Bool, visible: Bool
    ) -> VectorStep:
        var now = now_in if isfinite(now_in) else self.last_wall_t
        self.last_wall_t = now
        if not visible:
            if self.has_sampled:
                return _step(self.sampled_t, self.sampled_hold, False, 0.0, Optional[Float64]())
            return _step(0.0, False, False, 0.0, Optional[Float64]())
        if self.scene.is_static():
            var changed = not (self.has_sampled and self.sampled_t == 0.0 and not self.sampled_hold)
            if changed:
                self.rev += 1
                self.has_sampled = True
                self.sampled_t = 0.0
                self.sampled_hold = False
                self.has_sample_wall = True
                self.last_sample_wall_t = now
            self.last_playback = playback
            return _step(0.0, False, changed, 0.0, Optional[Float64]())

        var dur = Float64(self.scene.duration())
        var is_indef = self.scene.is_indefinite()
        var raw = self.clock.advance(playback, dur, is_indef, now, reduced)
        var step_secs = self.rate.step_secs()

        # Capped sampling cadence while playback parameters are unchanged and advancing.
        if step_secs and raw.advancing and playback == self.last_playback and self.has_sampled and self.has_sample_wall:
            var cap = step_secs.value()
            var prev_wall = self.last_sample_wall_t
            if now >= prev_wall and (now - prev_wall) + EPS < cap:
                var hold_wake = self.hold_wake(playback, self.sampled_t, raw.velocity, now)
                var next_wake = Optional[Float64]()
                if hold_wake:
                    next_wake = Optional[Float64](max(hold_wake.value(), prev_wall + cap))
                return _step(self.sampled_t, self.sampled_hold, False, raw.velocity, next_wake)

        var eff_t = self.scene.normalize_time(raw.sample_t, raw.hold_end)
        var changed = (not self.has_sampled) or abs(eff_t - self.sampled_t) > EPS or raw.hold_end != self.sampled_hold
        if changed:
            self.rev += 1
        self.has_sampled = True
        self.sampled_t = eff_t
        self.sampled_hold = raw.hold_end
        self.has_sample_wall = True
        self.last_sample_wall_t = now
        self.last_playback = playback

        # A paused or finished clip sleeps: zero velocity never wakes.
        var velocity = raw.velocity if raw.advancing else Float64(0.0)
        var wake = self.hold_wake(playback, eff_t, velocity, now)
        if step_secs:
            var s = step_secs.value()
            if wake:
                wake = Optional[Float64](max(wake.value(), now + s))
        return _step(eff_t, raw.hold_end, changed, raw.velocity, wake)

    def hold_wake(self, playback: AnimPlayback, eff_t: Float64, v: Float64, now: Float64) -> Optional[Float64]:
        """When the next frame is due moving at velocity `v` from `eff_t`: `now` while the scene changes,
        the end of a flat hold, or the clip's end when looping; `None` when nothing will."""
        var speed = abs(v)
        var forward = v > 0.0
        var dur = Float64(self.scene.duration())
        if not isfinite(speed) or speed <= EPS:
            return None
        var act = self.scene.activity_at(eff_t, forward)
        if act.kind == 2:
            return Optional[Float64](now)
        if act.kind == 1:
            var left = (act.until - eff_t) if forward else (eff_t - act.until)
            return Optional[Float64](now + max(left, 0.0) / speed)
        var loop_mode = playback.resolve_loop(self.scene.is_indefinite())
        if loop_mode == AnimLoop.Once:
            return None
        if dur <= 0.0:
            return None
        var target = dur if forward else Float64(0.0)
        var left_loop = (target - eff_t) if forward else (eff_t - target)
        return Optional[Float64](now + max(left_loop, 0.0) / speed)

    def sample_shape(self) -> Shape:
        return self.sample_into(Shape())

    def sample_into(self, var out: Shape) -> Shape:
        """Samples the scene at the player's current position, reusing `out`'s capacity."""
        var t = self.sampled_t if self.has_sampled else Float64(0.0)
        var hold = self.has_sampled and self.sampled_hold
        return self.scene.sample_into_at(t, hold, out^)

    def sample_into_in(self, viewport: SIMD[DType.float32, 2], fit: VectorFit, var out: Shape) -> Shape:
        """Samples the current position fitted into `viewport`."""
        var t = self.sampled_t if self.has_sampled else Float64(0.0)
        var hold = self.has_sampled and self.sampled_hold
        return self.scene.sample_into_in(viewport, t, hold, fit, out^)

    def sync_live_shape(self, mut live: LiveShape) -> Bool:
        """Evaluates the current frame into a recycled buffer and stores it. Returns `True` when the
        emitted `Shape` changed (`LiveShape.set`)."""
        var buf = live.take_spare()
        var shaped = self.sample_into(buf^)
        return live.set(shaped^)

    def sync_live_shape_in(
        self, mut live: LiveShape, viewport: SIMD[DType.float32, 2], fit: VectorFit
    ) -> Bool:
        var buf = live.take_spare()
        var shaped = self.sample_into_in(viewport, fit, buf^)
        return live.set(shaped^)

    def step_and_sync(mut self, now: Float64, reduced_motion: Bool, visible: Bool, mut live: LiveShape) -> VectorStep:
        """Advances with `step` and syncs `live` only when the step changed the sample."""
        var st = self.step(now, reduced_motion, visible)
        if st.changed:
            _ = self.sync_live_shape(live)
        return st
