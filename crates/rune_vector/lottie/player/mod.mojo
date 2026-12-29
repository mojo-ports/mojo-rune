# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/player.rs
# (struct, builders, transport, playback math) and crates/rune-vector/src/lottie/player/sample.rs
# (`step` entry and its helpers `record_sample`, `make_step`, `compute_hold_wake`).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stateful playback driver `LottiePlayer` for a lottie animation (78.10a and 78.10b).

Deviations:
- Rust `Arc<LottieAnimation>` is a `LottieAnimation` held by value (its `VectorScene` is copied).
  `animation()`, `scene()` and `to_vector_player()` return copies for the same reason.
- `Option<(f64, bool)>`, `Option<f64>` and `Option<[f64; 2]>` fields are split into `has_*` flags.
- Rust fields named like methods (`speed`, `rev`) are stored as `speed_` and `rev_`.
- `step_with_progress` takes the `f32` value; the caller reads its `Live<f32>` handle.
- `step` and its helpers live here, not in a `sample.mojo` child (Mojo has no split impl blocks).
  `sample_shape*`, `sync_live_shape*` and `step_and_sync` stay with 78.12 (`lottie/player/sample.mojo`).
- `on_complete` and the `LiveRev` handle are deferred: the first needs a closure, the second `Live`.
- `Arc<Mutex<..>>` sharing is not needed: Mojo 1.3 has no threads, so the player is owned by value.
"""

from std.math import isfinite

from rune_motion.playback import AnimLoop, AnimPlayback, PlaybackClock
from rune_motion.rate import AnimRate
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.player import VectorPlayer
from rune_vector.scene import VectorScene

comptime EPS: Float64 = 1e-9


def _clamp64(x: Float64, lo: Float64, hi: Float64) -> Float64:
    return min(max(x, lo), hi)


@fieldwise_init
struct LottieStep(Copyable, ImplicitlyCopyable):
    """Result of advancing a `LottiePlayer` to a runtime timestamp (`LottieStep` in player.rs)."""

    var sample_t: Float64
    var frame: Float64
    var progress: Float32
    var hold_end: Bool
    var advancing: Bool
    var changed: Bool
    var completed: Bool
    var velocity: Float64
    var next_wake_at: Optional[Float64]


struct LottiePlayer(Copyable):
    """Stateful, deterministic, headless-friendly playback driver for a lottie animation.

    Supports play, pause, stop, looping, ping-pong, reverse speeds, frame/second/progress seeking,
    playback segments, named markers, a reduced-motion static frame, visibility gating, `AnimRate`
    capping and flat-hold idle sleep.
    """

    var anim: LottieAnimation
    var playing: Bool
    var loop_mode: AnimLoop
    var speed_: Float32
    var rate: AnimRate
    var restart_token: UInt64
    var has_segment: Bool
    var segment_lo: Float64
    var segment_hi: Float64
    var reduced_motion_frame: Float64
    var has_pending_seek: Bool
    var pending_seek: Float64
    var explicit_seek_active: Bool
    var clock: PlaybackClock
    var last_playback: AnimPlayback
    var has_last_sampled: Bool
    var last_sampled_t: Float64
    var last_sampled_hold: Bool
    var has_last_sample_wall: Bool
    var last_sample_wall_t: Float64
    var last_wall_t: Float64
    var was_advancing: Bool
    var completed: Bool
    var rev_: UInt64

    def __init__(out self, var anim: LottieAnimation):
        """Starts playing (`AnimLoop.Once`, 1.0x, display rate, reduced-motion frame at `in_frame`)."""
        var in_frame = anim.in_frame
        self.anim = anim^
        self.playing = True
        self.loop_mode = AnimLoop.Once
        self.speed_ = 1.0
        self.rate = AnimRate.DISPLAY_RATE()
        self.restart_token = 0
        self.has_segment = False
        self.segment_lo = 0.0
        self.segment_hi = 0.0
        self.reduced_motion_frame = in_frame
        self.has_pending_seek = False
        self.pending_seek = 0.0
        self.explicit_seek_active = False
        self.clock = PlaybackClock()
        self.last_playback = AnimPlayback.AUTO()
        self.has_last_sampled = False
        self.last_sampled_t = 0.0
        self.last_sampled_hold = False
        self.has_last_sample_wall = False
        self.last_sample_wall_t = 0.0
        self.last_wall_t = 0.0
        self.was_advancing = False
        self.completed = False
        self.rev_ = 0

    # Accessors (copies, see module docstring).

    def animation(self) -> LottieAnimation:
        return self.anim.copy()

    def scene(self) -> VectorScene:
        return self.anim.scene.copy()

    def to_vector_player(self) -> VectorPlayer:
        """Standalone `VectorPlayer` over the same scene, playback configuration and rate."""
        return VectorPlayer(self.anim.scene.copy()).with_playback(self.active_playback()).with_rate(self.rate)

    # Builders.

    def with_autoplay(var self, autoplay: Bool) -> LottiePlayer:
        self.playing = autoplay
        return self^

    def with_looping(var self, looping: Bool) -> LottiePlayer:
        self.loop_mode = AnimLoop.Loop if looping else AnimLoop.Once
        return self^

    def with_loop_mode(var self, mode: AnimLoop) -> LottiePlayer:
        self.loop_mode = mode
        return self^

    def with_speed(var self, speed: Float32) -> LottiePlayer:
        self.speed_ = speed if isfinite(speed) else Float32(1.0)
        return self^

    def with_rate(var self, rate: AnimRate) -> LottiePlayer:
        self.rate = rate
        return self^

    def with_fps(var self, fps: Float32) -> LottiePlayer:
        self.rate = AnimRate.from_fps(fps)
        return self^

    def with_reduced_motion_frame(var self, frame: Float64) -> LottiePlayer:
        self.set_reduced_motion_frame(frame)
        return self^

    def with_segment_frames(var self, from_frame: Float64, to_frame: Float64) -> LottiePlayer:
        self.set_segment_frames(from_frame, to_frame)
        return self^

    # Window and playback math.

    def active_window(self) -> Tuple[Float64, Float64]:
        """`(start, end)` in scene seconds of the segment, or of the full clip."""
        if self.has_segment:
            return (self.segment_lo, self.segment_hi)
        return (0.0, self.anim.duration_secs())

    def active_playback(self) -> AnimPlayback:
        var pb: AnimPlayback
        if self.playing:
            pb = AnimPlayback.play().with_loop_mode(self.loop_mode).speed(self.speed_)
        else:
            pb = AnimPlayback.paused()
        if self.restart_token != 0 and self.playing:
            pb = pb.restart(self.restart_token)
        return pb

    # Transport.

    def play(mut self):
        """Starts or resumes playback. A completed `Once` clip restarts from the window start."""
        if self.completed and self.loop_mode == AnimLoop.Once:
            self.completed = False
            self.was_advancing = False
            self.restart_token = self.restart_token + 1
        self.explicit_seek_active = False
        self.playing = True

    def pause(mut self):
        self.playing = False
        self.was_advancing = False

    def stop(mut self):
        """Stops and rewinds to frame 0 (or the active segment start)."""
        var win_start = self.active_window()[0]
        self.playing = False
        self.completed = False
        self.was_advancing = False
        self.explicit_seek_active = False
        self.has_pending_seek = True
        self.pending_seek = 0.0
        self.has_last_sampled = True
        self.last_sampled_t = win_start
        self.last_sampled_hold = False
        self.has_last_sample_wall = False
        self.rev_ = self.rev_ + 1

    def set_looping(mut self, looping: Bool):
        self.loop_mode = AnimLoop.Loop if looping else AnimLoop.Once
        if looping:
            self.completed = False

    def set_loop_mode(mut self, mode: AnimLoop):
        self.loop_mode = mode
        if mode != AnimLoop.Once:
            self.completed = False

    def set_speed(mut self, speed: Float32):
        if isfinite(speed):
            self.speed_ = speed

    def set_rate(mut self, rate: AnimRate):
        self.rate = rate

    def set_fps(mut self, fps: Float32):
        self.rate = AnimRate.from_fps(fps)

    def set_reduced_motion_frame(mut self, frame: Float64):
        if isfinite(frame):
            self.reduced_motion_frame = _clamp64(frame, self.anim.in_frame, self.anim.out_frame)

    def seek_secs(mut self, secs: Float64):
        """Seeks to `secs` in scene time, clamped to the active window; keeps playing/paused state."""
        var win = self.active_window()
        var win_start = win[0]
        var win_end = win[1]
        var win_dur = max(win_end - win_start, 0.0)
        var target = _clamp64(secs, win_start, win_end) if isfinite(secs) else win_start
        var local = _clamp64(target - win_start, 0.0, win_dur)
        var hold_end = local >= win_dur - EPS and win_dur > 0.0
        self.has_pending_seek = True
        self.pending_seek = local
        self.explicit_seek_active = not self.playing
        self.completed = False
        self.has_last_sampled = True
        self.last_sampled_t = target
        self.last_sampled_hold = hold_end
        self.has_last_sample_wall = False
        self.rev_ = self.rev_ + 1

    def seek_frame(mut self, frame: Float64):
        self.seek_secs(self.anim.frame_to_secs(frame))

    def seek_progress(mut self, progress: Float32):
        var p = _clamp64(Float64(progress), 0.0, 1.0) if isfinite(progress) else Float64(0.0)
        var win = self.active_window()
        var target = win[0] + max(win[1] - win[0], 0.0) * p
        self.seek_secs(target)

    def set_segment_frames(mut self, from_frame: Float64, to_frame: Float64):
        """Restricts playback to `[from_frame, to_frame]` and rewinds to the segment start."""
        var s0 = self.anim.frame_to_secs(from_frame)
        var s1 = self.anim.frame_to_secs(to_frame)
        var lo = s0 if s0 <= s1 else s1
        var hi = s1 if s0 <= s1 else s0
        self.has_segment = True
        self.segment_lo = lo
        self.segment_hi = hi
        self.completed = False
        self.was_advancing = False
        self.has_pending_seek = True
        self.pending_seek = 0.0
        self.has_last_sampled = True
        self.last_sampled_t = lo
        self.last_sampled_hold = False
        self.has_last_sample_wall = False
        self.rev_ = self.rev_ + 1

    def play_marker(mut self, name: String) -> Bool:
        """Selects and plays a named marker segment. Returns False when no marker has `name`."""
        var found = self.anim.marker(name)
        if not found:
            return False
        var marker = found.value()
        var to_frame = marker.end_frame() if marker.duration_frames > 0.0 else self.anim.out_frame
        self.set_segment_frames(marker.frame, to_frame)
        self.play()
        return True

    def clear_segment(mut self):
        if self.has_segment:
            self.has_segment = False
            self.completed = False
            self.was_advancing = False
            self.has_pending_seek = True
            self.pending_seek = 0.0
            self.has_last_sampled = True
            self.last_sampled_t = 0.0
            self.last_sampled_hold = False
            self.has_last_sample_wall = False
            self.rev_ = self.rev_ + 1

    # Queries.

    def is_playing(self) -> Bool:
        return self.playing

    def is_looping(self) -> Bool:
        return self.loop_mode != AnimLoop.Once

    def is_completed(self) -> Bool:
        return self.completed

    def speed(self) -> Float32:
        return self.speed_

    def position_secs(self) -> Float64:
        if self.has_last_sampled:
            return self.last_sampled_t
        return self.active_window()[0]

    def current_frame(self) -> Float64:
        return self.anim.secs_to_frame(self.position_secs())

    def progress(self) -> Float32:
        var win = self.active_window()
        var dur = max(win[1] - win[0], 0.0)
        if dur <= EPS:
            return 0.0
        return Float32(_clamp64((self.position_secs() - win[0]) / dur, 0.0, 1.0))

    def rev(self) -> UInt64:
        """Revision incremented on every changed visible step or seek."""
        return self.rev_

    # Step entry (sample.rs).

    def step(mut self, now: Float64, reduced_motion: Bool, visible: Bool) -> LottieStep:
        """Advances playback to runtime timestamp `now` (seconds) under the reduced-motion and
        visibility gates."""
        return self._step_inner(False, Float32(0.0), now, reduced_motion, visible)

    def step_with_progress(
        mut self, progress: Float32, now: Float64, reduced_motion: Bool, visible: Bool
    ) -> LottieStep:
        """Advances with the sample position overridden by normalized `progress` (`0.0..=1.0`),
        honored even under reduced motion."""
        return self._step_inner(True, progress, now, reduced_motion, visible)

    def _step_inner(
        mut self, has_live: Bool, live_p: Float32, now_in: Float64, reduced_motion: Bool, visible: Bool
    ) -> LottieStep:
        var now = now_in if isfinite(now_in) else self.last_wall_t
        self.last_wall_t = now
        var win = self.active_window()
        var win_start = win[0]
        var win_end = win[1]
        var win_dur = max(win_end - win_start, 0.0)

        if not visible:
            var hidden_t = win_start
            var hidden_hold = False
            if self.has_last_sampled:
                hidden_t = self.last_sampled_t
                hidden_hold = self.last_sampled_hold
            return self._make_step(hidden_t, hidden_hold, False, False, False, 0.0, Optional[Float64]())

        # An explicit progress scrub takes precedence, even under reduced motion.
        if has_live:
            var p = _clamp64(Float64(live_p), 0.0, 1.0) if isfinite(live_p) else Float64(0.0)
            var scrub_t = win_start + win_dur * p
            var scrub_hold = p >= 1.0 and win_dur > 0.0
            var scrub_changed = self._record_sample(scrub_t, scrub_hold, now)
            return self._make_step(scrub_t, scrub_hold, False, scrub_changed, False, 0.0, Optional[Float64]())

        # Reduced motion holds the static frame with zero wakeups, unless a seek is in effect.
        if reduced_motion and not self.explicit_seek_active and not self.has_pending_seek:
            var rm_t = self.anim.frame_to_secs(self.reduced_motion_frame)
            var rm_hold = self.reduced_motion_frame >= self.anim.out_frame and self.anim.duration_secs() > 0.0
            self.was_advancing = False
            var rm_changed = self._record_sample(rm_t, rm_hold, now)
            return self._make_step(rm_t, rm_hold, False, rm_changed, False, 0.0, Optional[Float64]())

        if self.has_pending_seek:
            var seek_local = self.pending_seek
            self.has_pending_seek = False
            var seek_pb = AnimPlayback.seconds(Float32(seek_local))
            _ = self.clock.advance(seek_pb, win_dur, False, now, False)
            if not self.playing or reduced_motion:
                var seek_t = win_start + seek_local
                var seek_hold = seek_local >= win_dur - EPS and win_dur > 0.0
                self.last_playback = seek_pb
                var seek_changed = self._record_sample(seek_t, seek_hold, now)
                return self._make_step(seek_t, seek_hold, False, seek_changed, False, 0.0, Optional[Float64]())

        if self.anim.scene.is_static() or win_dur <= EPS:
            var static_changed = self._record_sample(win_start, False, now)
            var just_completed = False
            if self.playing and self.loop_mode == AnimLoop.Once and not self.completed:
                self.completed = True
                just_completed = True
            return self._make_step(win_start, False, False, static_changed, just_completed, 0.0, Optional[Float64]())

        var playback = self.active_playback()
        var raw = self.clock.advance(playback, win_dur, False, now, reduced_motion)
        var step_secs = self.rate.step_secs()

        # Capped sampling cadence while advancing with unchanged playback.
        if step_secs and raw.advancing and playback == self.last_playback and self.has_last_sampled and self.has_last_sample_wall:
            var prev_wall = self.last_sample_wall_t
            var cadence = step_secs.value()
            if now >= prev_wall and (now - prev_wall) + EPS < cadence:
                var prev_t = self.last_sampled_t
                var prev_hold = self.last_sampled_hold
                var rate_wake = prev_wall + cadence
                var hold_wake = self._compute_hold_wake(prev_t, raw.velocity, win_start, win_end, now)
                var capped_wake = Optional[Float64]()
                if hold_wake:
                    capped_wake = Optional[Float64](max(hold_wake.value(), rate_wake))
                var capped_advancing = capped_wake.__bool__()
                var capped_velocity = raw.velocity if capped_advancing else Float64(0.0)
                return self._make_step(prev_t, prev_hold, capped_advancing, False, False, capped_velocity, capped_wake)

        var sample_t = _clamp64(win_start + raw.sample_t, win_start, win_end)
        var changed = self._record_sample(sample_t, raw.hold_end, now)
        self.last_playback = playback

        var just_done = False
        if self.playing and self.loop_mode == AnimLoop.Once and self.speed_ != 0.0 and not reduced_motion:
            var at_end: Bool
            if self.speed_ > 0.0:
                at_end = raw.hold_end or raw.sample_t >= win_dur - EPS
            else:
                at_end = raw.sample_t <= EPS
            if raw.advancing:
                self.was_advancing = True
                self.completed = False
            elif at_end and (self.was_advancing or not self.completed):
                self.was_advancing = False
                if not self.completed:
                    self.completed = True
                    just_done = True
        else:
            self.was_advancing = raw.advancing

        var next_wake = Optional[Float64]()
        if raw.advancing and raw.velocity != 0.0:
            var hold_wake = self._compute_hold_wake(sample_t, raw.velocity, win_start, win_end, now)
            if hold_wake and step_secs:
                next_wake = Optional[Float64](max(hold_wake.value(), now + step_secs.value()))
            elif hold_wake:
                next_wake = hold_wake
        var advancing = next_wake.__bool__()
        var velocity = raw.velocity if advancing else Float64(0.0)
        return self._make_step(sample_t, raw.hold_end, advancing, changed, just_done, velocity, next_wake)

    def _record_sample(mut self, sample_t: Float64, hold_end: Bool, now: Float64) -> Bool:
        var changed: Bool
        if not self.has_last_sampled:
            changed = True
        else:
            changed = abs(sample_t - self.last_sampled_t) > EPS or hold_end != self.last_sampled_hold
        if changed:
            self.rev_ = self.rev_ + 1
        self.has_last_sampled = True
        self.last_sampled_t = sample_t
        self.last_sampled_hold = hold_end
        self.has_last_sample_wall = True
        self.last_sample_wall_t = now
        return changed

    def _make_step(
        self,
        sample_t: Float64,
        hold_end: Bool,
        advancing: Bool,
        changed: Bool,
        completed: Bool,
        velocity: Float64,
        next_wake_at: Optional[Float64],
    ) -> LottieStep:
        var win = self.active_window()
        var dur = max(win[1] - win[0], 0.0)
        var progress = Float32(0.0)
        if dur > EPS:
            progress = Float32(_clamp64((sample_t - win[0]) / dur, 0.0, 1.0))
        return LottieStep(
            sample_t,
            self.anim.secs_to_frame(sample_t),
            progress,
            hold_end,
            advancing,
            changed,
            completed,
            velocity,
            next_wake_at,
        )

    def _compute_hold_wake(
        self, sample_t: Float64, velocity: Float64, win_start: Float64, win_end: Float64, now: Float64
    ) -> Optional[Float64]:
        var speed = abs(velocity)
        if not isfinite(speed) or speed <= EPS:
            return Optional[Float64]()
        var forward = velocity > 0.0
        var act = self.anim.scene.activity_at(sample_t, forward)
        if act.kind == 2:
            return Optional[Float64](now)
        if act.kind == 1:
            var clamped = _clamp64(act.until, win_start, win_end)
            var hold_delta = max(clamped - sample_t, 0.0) if forward else max(sample_t - clamped, 0.0)
            return Optional[Float64](now + hold_delta / speed)
        # Static activity: wake at the window boundary (Once) or at the wrap point (Loop, PingPong).
        if self.loop_mode == AnimLoop.Once:
            var once_delta = max(win_end - sample_t, 0.0) if forward else max(sample_t - win_start, 0.0)
            if once_delta <= EPS:
                return Optional[Float64]()
            return Optional[Float64](now + once_delta / speed)
        if win_end - win_start <= EPS:
            return Optional[Float64]()
        var loop_delta = max(win_end - sample_t, 0.0) if forward else max(sample_t - win_start, 0.0)
        return Optional[Float64](now + loop_delta / speed)

    def current_sample_state(self) -> Tuple[Float64, Bool]:
        if self.has_last_sampled:
            return (self.last_sampled_t, self.last_sampled_hold)
        return (self.active_window()[0], False)
