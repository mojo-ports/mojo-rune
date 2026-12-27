# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/playback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Renderer-agnostic interactive playback controls and timeline cursor for animated vector graphics.

Deviations: `loop_mode` the builder is `with_loop_mode`; `speed`/`restart`/`progress`/`seconds`
builders keep their names but `AnimPlayback.AUTO` and `play()` etc. are static functions;
`Hash` is `__hash__` over the same fields.
"""
from std.math import isfinite, isnan, floor
from std.hash import Hasher
from std.ffi import external_call
from std.memory import bitcast


enum AnimLoop(Copyable, ImplicitlyCopyable, Equatable):
    """How clock-driven playback repeats at clip boundaries."""
    case Once
    case Loop
    case PingPong

    def disc(self) -> UInt8:
        match self:
            case AnimLoop.Once:
                return 0
            case AnimLoop.Loop:
                return 1
            case AnimLoop.PingPong:
                return 2


union PlaybackMode(Copyable, ImplicitlyCopyable):
    case Auto()
    case Play()
    case Pause()
    case Progress(Float32)
    case Seconds(Float32)

    def disc(self) -> UInt8:
        match self:
            case PlaybackMode.Auto():
                return 0
            case PlaybackMode.Play():
                return 1
            case PlaybackMode.Pause():
                return 2
            case PlaybackMode.Progress(_):
                return 3
            case PlaybackMode.Seconds(_):
                return 4

    def payload_bits(self) -> UInt32:
        match self:
            case PlaybackMode.Progress(v):
                return bitcast[DType.uint32](v)
            case PlaybackMode.Seconds(v):
                return bitcast[DType.uint32](v)
            case _:
                return 0

    def is_auto(self) -> Bool:
        match self:
            case PlaybackMode.Auto():
                return True
            case _:
                return False


def norm_zero(v: Float32) -> Float32:
    return Float32(0.0) if v == 0.0 else v


def norm_progress(p: Float32) -> Float32:
    if not isfinite(p):
        return Float32(1.0) if (p > 0.0 and not isnan(p)) else Float32(0.0)
    if p <= 0.0:
        return 0.0
    if p >= 1.0:
        return 1.0
    return p


def norm_seconds(s: Float32) -> Float32:
    return s if (isfinite(s) and s > 0.0) else Float32(0.0)


def norm_speed(speed: Float32) -> Float32:
    return norm_zero(speed) if isfinite(speed) else Float32(1.0)


struct AnimPlayback(Copyable, ImplicitlyCopyable, Equatable, Hashable, Defaultable):
    """Application-controlled playback configuration for an animated vector clip."""
    var mode: PlaybackMode
    var speed_: Float32
    var loop_mode_: Optional[AnimLoop]
    var restart_token_: UInt64
    var reduced_motion_snap: Bool

    def __init__(out self):
        """`AUTO`."""
        self.mode = PlaybackMode.Auto()
        self.speed_ = 1.0
        self.loop_mode_ = Optional[AnimLoop]()
        self.restart_token_ = 0
        self.reduced_motion_snap = False

    @staticmethod
    def AUTO() -> AnimPlayback:
        return AnimPlayback()

    @staticmethod
    def play() -> AnimPlayback:
        var a = AnimPlayback()
        a.mode = PlaybackMode.Play()
        return a

    @staticmethod
    def paused() -> AnimPlayback:
        var a = AnimPlayback()
        a.mode = PlaybackMode.Pause()
        return a

    @staticmethod
    def progress(progress: Float32) -> AnimPlayback:
        var a = AnimPlayback()
        a.mode = PlaybackMode.Progress(norm_progress(progress))
        return a

    @staticmethod
    def seconds(seconds: Float32) -> AnimPlayback:
        var a = AnimPlayback()
        a.mode = PlaybackMode.Seconds(norm_seconds(seconds))
        return a

    def playing(self, playing: Bool) -> AnimPlayback:
        var a = self
        a.mode = PlaybackMode.Play() if playing else PlaybackMode.Pause()
        return a

    def _autoplay(mut self):
        if self.mode.is_auto():
            self.mode = PlaybackMode.Play()

    def speed(self, speed: Float32) -> AnimPlayback:
        var a = self
        a.speed_ = norm_speed(speed)
        a._autoplay()
        return a

    def reverse(self) -> AnimPlayback:
        var a = self
        var mag = Float32(1.0) if a.speed_ == 0.0 else (-a.speed_ if a.speed_ < 0.0 else a.speed_)
        a.speed_ = -mag
        a._autoplay()
        return a

    def reversed(self, reversed: Bool) -> AnimPlayback:
        var a = self
        var mag: Float32
        if a.speed_ == 0.0:
            mag = Float32(1.0) if reversed else Float32(0.0)
        elif a.speed_ < 0.0:
            mag = -a.speed_
        else:
            mag = a.speed_
        a.speed_ = -mag if reversed else mag
        a._autoplay()
        return a

    def with_loop_mode(self, mode: AnimLoop) -> AnimPlayback:
        var a = self
        a.loop_mode_ = Optional[AnimLoop](mode)
        a._autoplay()
        return a

    def once(self) -> AnimPlayback:
        return self.with_loop_mode(AnimLoop.Once)

    def looping(self) -> AnimPlayback:
        return self.with_loop_mode(AnimLoop.Loop)

    def ping_pong(self) -> AnimPlayback:
        return self.with_loop_mode(AnimLoop.PingPong)

    def restart(self, token: UInt64) -> AnimPlayback:
        var a = self
        a.restart_token_ = token
        a._autoplay()
        return a

    def snap_on_reduced_motion(self, snap: Bool) -> AnimPlayback:
        var a = self
        a.reduced_motion_snap = snap
        return a

    def is_auto(self) -> Bool:
        return self.mode.is_auto()

    def is_playing(self) -> Bool:
        match self.mode:
            case PlaybackMode.Play():
                return True
            case _:
                return False

    def is_paused(self) -> Bool:
        match self.mode:
            case PlaybackMode.Pause():
                return True
            case _:
                return False

    def is_explicit_seek(self) -> Bool:
        match self.mode:
            case PlaybackMode.Progress(_) | PlaybackMode.Seconds(_):
                return True
            case _:
                return False

    def speed_factor(self) -> Float32:
        return self.speed_

    def configured_loop_mode(self) -> Optional[AnimLoop]:
        return self.loop_mode_

    def resolve_loop(self, is_indefinite: Bool) -> AnimLoop:
        if self.loop_mode_:
            return self.loop_mode_.value()
        return AnimLoop.Loop if is_indefinite else AnimLoop.Once

    def restart_token(self) -> UInt64:
        return self.restart_token_

    def snaps_on_reduced_motion(self) -> Bool:
        return self.reduced_motion_snap

    def explicit_progress(self) -> Optional[Float32]:
        match self.mode:
            case PlaybackMode.Progress(p):
                return Optional[Float32](p)
            case _:
                return Optional[Float32]()

    def explicit_seconds(self) -> Optional[Float32]:
        match self.mode:
            case PlaybackMode.Seconds(s):
                return Optional[Float32](s)
            case _:
                return Optional[Float32]()

    def _loop_disc(self) -> UInt8:
        if self.loop_mode_:
            return self.loop_mode_.value().disc() + 1
        return 0

    def __eq__(self, o: Self) -> Bool:
        return (
            self.mode.disc() == o.mode.disc()
            and (self.mode.payload_bits() == o.mode.payload_bits() or self._payload_f() == o._payload_f())
            and self.speed_ == o.speed_ and self._loop_disc() == o._loop_disc()
            and self.restart_token_ == o.restart_token_ and self.reduced_motion_snap == o.reduced_motion_snap
        )

    def _payload_f(self) -> Float32:
        match self.mode:
            case PlaybackMode.Progress(v):
                return v
            case PlaybackMode.Seconds(v):
                return v
            case _:
                return 0.0

    def __hash__[H: Hasher](self, mut hasher: H):
        self.mode.disc().__hash__(hasher)
        self.mode.payload_bits().__hash__(hasher)
        bitcast[DType.uint32](self.speed_).__hash__(hasher)
        self._loop_disc().__hash__(hasher)
        self.restart_token_.__hash__(hasher)
        self.reduced_motion_snap.__hash__(hasher)


@fieldwise_init
struct PlaybackSample(Copyable, ImplicitlyCopyable):
    """Output of sampling a `PlaybackClock` at a runtime timestamp."""
    var sample_t: Float64
    var advancing: Bool
    var velocity: Float64
    var hold_end: Bool


def rem_euclid(a: Float64, b: Float64) -> Float64:
    """Rust `f64::rem_euclid`: libm `fmod`, then `+ |b|` if negative."""
    var r = external_call["fmod", Float64](a, b)
    if r < 0.0:
        return r + abs(b)
    return r


def _clamp(x: Float64, lo: Float64, hi: Float64) -> Float64:
    return min(max(x, lo), hi)


struct PlaybackClock(Copyable, ImplicitlyCopyable, Defaultable):
    """Per-instance playback cursor advancing a clip of known duration under `AnimPlayback`."""
    var clip_t: Float64
    var ping_reverse_leg: Bool
    var unwrapped_auto: Bool
    var last_t: Float64
    var last_restart: UInt64
    var last_playback: AnimPlayback
    var initialized: Bool

    def __init__(out self):
        self.clip_t = 0.0
        self.ping_reverse_leg = False
        self.unwrapped_auto = False
        self.last_t = 0.0
        self.last_restart = 0
        self.last_playback = AnimPlayback()
        self.initialized = False

    @staticmethod
    def new() -> PlaybackClock:
        return PlaybackClock()

    def position(self) -> Float64:
        return self.clip_t

    def peek(
        self, playback: AnimPlayback, duration: Float64, is_indefinite: Bool, now: Float64, reduced_motion: Bool
    ) -> PlaybackSample:
        var copy = self
        return copy.advance(playback, duration, is_indefinite, now, reduced_motion)

    def is_live(
        self, playback: AnimPlayback, duration: Float64, is_indefinite: Bool, now: Float64, reduced_motion: Bool
    ) -> Bool:
        return self.peek(playback, duration, is_indefinite, now, reduced_motion).advancing

    def advance(
        mut self, playback: AnimPlayback, duration: Float64, is_indefinite: Bool, now_in: Float64, reduced_motion: Bool
    ) -> PlaybackSample:
        var dur = duration if (isfinite(duration) and duration > 0.0) else Float64(0.0)
        var now = now_in if isfinite(now_in) else self.last_t
        match playback.mode:
            case PlaybackMode.Progress(p):
                var sample_t = Float64(p) * dur
                self.clip_t = sample_t
                self.ping_reverse_leg = False
                self.unwrapped_auto = False
                self.last_t = now
                self.last_restart = playback.restart_token_
                self.last_playback = playback
                self.initialized = True
                return PlaybackSample(sample_t, False, 0.0, p >= 1.0 and dur > 0.0)
            case PlaybackMode.Seconds(s):
                var sample_t = Float64(s)
                self.clip_t = sample_t
                self.ping_reverse_leg = False
                self.unwrapped_auto = False
                self.last_t = now
                self.last_restart = playback.restart_token_
                self.last_playback = playback
                self.initialized = True
                return PlaybackSample(sample_t, False, 0.0, dur > 0.0 and abs(sample_t - dur) <= 1e-9)
            case _:
                pass
        var restarting = self.initialized and playback.restart_token_ != self.last_restart
        if self.initialized and (not restarting) and playback != self.last_playback and now > self.last_t:
            var prev = self.last_playback
            _ = self.step_steady(prev, dur, is_indefinite, now, reduced_motion)
        if restarting:
            self.last_restart = playback.restart_token_
            self.last_t = now
            self.ping_reverse_leg = False
            self.unwrapped_auto = False
            self.clip_t = dur if playback.speed_ < 0.0 else Float64(0.0)
        var sample = self.step_steady(playback, dur, is_indefinite, now, reduced_motion)
        self.last_playback = playback
        return sample

    def step_steady(
        mut self, playback: AnimPlayback, dur: Float64, is_indefinite: Bool, now: Float64, reduced_motion: Bool
    ) -> PlaybackSample:
        match playback.mode:
            case PlaybackMode.Auto():
                if reduced_motion:
                    self.clip_t = 0.0
                    self.ping_reverse_leg = False
                    self.unwrapped_auto = False
                    self.last_t = now
                    self.last_restart = playback.restart_token_
                    self.initialized = True
                    return PlaybackSample(0.0, False, 0.0, False)
                if is_indefinite:
                    var sample_t = max(now, 0.0)
                    self.clip_t = sample_t
                    self.ping_reverse_leg = False
                    self.unwrapped_auto = True
                    self.last_t = now
                    self.last_restart = playback.restart_token_
                    self.initialized = True
                    return PlaybackSample(sample_t, True, 1.0, False)
                self.unwrapped_auto = False
                if not self.initialized:
                    self.clip_t = 0.0
                    self.ping_reverse_leg = False
                    self.last_t = now
                    self.last_restart = playback.restart_token_
                    self.initialized = True
                else:
                    var dt = max(now - self.last_t, 0.0)
                    var nxt = self.clip_t + dt
                    self.clip_t = max(nxt, 0.0) if isfinite(nxt) else dur
                    self.last_t = now
                var advancing = dur > 0.0 and self.clip_t < dur
                return PlaybackSample(self.clip_t, advancing, 1.0 if advancing else 0.0, False)
            case PlaybackMode.Pause():
                if not self.initialized:
                    self.clip_t = 0.0
                    self.ping_reverse_leg = False
                    self.unwrapped_auto = False
                    self.last_restart = playback.restart_token_
                    self.initialized = True
                self.last_t = now
                return PlaybackSample(
                    self.clip_t, False, 0.0, (not self.unwrapped_auto) and dur > 0.0 and abs(self.clip_t - dur) <= 1e-9
                )
            case PlaybackMode.Play():
                return self.step_play(playback, dur, is_indefinite, now, reduced_motion)
            case _:
                self.last_t = now
                return PlaybackSample(self.clip_t, False, 0.0, dur > 0.0 and abs(self.clip_t - dur) <= 1e-9)

    def step_play(
        mut self, playback: AnimPlayback, dur: Float64, is_indefinite: Bool, now: Float64, reduced_motion: Bool
    ) -> PlaybackSample:
        var loop_mode = playback.resolve_loop(is_indefinite)
        var speed = Float64(playback.speed_)
        if reduced_motion:
            var sample_t = Float64(0.0)
            if playback.reduced_motion_snap and loop_mode == AnimLoop.Once and speed != 0.0:
                sample_t = dur if speed > 0.0 else Float64(0.0)
            self.clip_t = sample_t
            self.ping_reverse_leg = False
            self.unwrapped_auto = False
            self.last_t = now
            self.last_restart = playback.restart_token_
            self.initialized = True
            return PlaybackSample(sample_t, False, 0.0, dur > 0.0 and abs(sample_t - dur) <= 1e-9)
        if not self.initialized:
            self.clip_t = dur if speed < 0.0 else Float64(0.0)
            self.ping_reverse_leg = False
            self.unwrapped_auto = False
            self.last_t = now
            self.last_restart = playback.restart_token_
            self.initialized = True
        elif self.unwrapped_auto:
            self.clip_t = rem_euclid(self.clip_t, dur) if dur > 0.0 else Float64(0.0)
            self.unwrapped_auto = False
        if speed == 0.0 or dur <= 0.0:
            self.last_t = now
            var clamped = _clamp(self.clip_t, 0.0, dur)
            self.clip_t = clamped
            return PlaybackSample(clamped, False, 0.0, dur > 0.0 and abs(clamped - dur) <= 1e-9)
        var dt = max(now - self.last_t, 0.0)
        self.last_t = now
        match loop_mode:
            case AnimLoop.Once:
                var nxt = self.clip_t + dt * speed
                if speed > 0.0:
                    if nxt >= dur:
                        self.clip_t = dur
                        return PlaybackSample(dur, False, 0.0, True)
                    self.clip_t = max(nxt, 0.0)
                    return PlaybackSample(self.clip_t, True, speed, False)
                elif nxt <= 0.0:
                    self.clip_t = 0.0
                    return PlaybackSample(0.0, False, 0.0, False)
                else:
                    var clamped = min(nxt, dur)
                    self.clip_t = clamped
                    return PlaybackSample(clamped, True, speed, abs(clamped - dur) <= 1e-9)
            case AnimLoop.Loop:
                var raw = self.clip_t + dt * speed
                var hold_start_end = dt == 0.0 and abs(raw - dur) <= 1e-9 and speed < 0.0
                var wrapped: Float64
                if hold_start_end:
                    wrapped = dur
                elif isfinite(raw):
                    wrapped = rem_euclid(raw, dur)
                elif isfinite(self.clip_t):
                    wrapped = rem_euclid(self.clip_t, dur)
                elif speed < 0.0:
                    wrapped = dur
                else:
                    wrapped = 0.0
                self.clip_t = wrapped
                return PlaybackSample(wrapped, True, speed, hold_start_end)
            case AnimLoop.PingPong:
                return self.step_ping_pong(dur, dt, speed)

    def step_ping_pong(mut self, dur: Float64, dt: Float64, speed: Float64) -> PlaybackSample:
        var period = 2.0 * dur
        var clamped = _clamp(self.clip_t, 0.0, dur)
        var sample_t: Float64
        var rev_leg: Bool
        var velocity: Float64
        if not isfinite(period):
            var step = dt * speed
            if not isfinite(step):
                sample_t = clamped
                rev_leg = self.ping_reverse_leg
                velocity = -speed if self.ping_reverse_leg else speed
            else:
                var leg0 = Float64(0.0)
                var off0 = clamped
                if self.ping_reverse_leg:
                    leg0 = 1.0
                    off0 = dur - clamped
                if off0 >= dur:
                    off0 = 0.0
                    leg0 += 1.0
                var direct = off0 + step
                var rem: Float64
                var q: Float64
                if isfinite(direct) and direct >= 0.0 and direct < dur:
                    rem = direct
                    q = leg0
                else:
                    var dq = floor(step / dur)
                    if step < 0.0 and dq == 0.0:
                        dq = -1.0
                    var drem = rem_euclid(step, dur)
                    if drem >= dur:
                        drem = 0.0
                        dq += 1.0
                    rem = off0 + drem
                    var carry = Float64(0.0)
                    if (not isfinite(rem)) or rem >= dur:
                        rem = _clamp(off0 - (dur - drem), 0.0, dur)
                        carry = 1.0
                    q = leg0 + dq + carry
                var odd = isfinite(q) and rem_euclid(q, 2.0) >= 1.0
                if not odd:
                    var flip = (abs(rem - dur) <= 1e-9 and speed > 0.0) or (rem <= 1e-9 and speed < 0.0)
                    sample_t = rem
                    rev_leg = False
                    velocity = -speed if flip else speed
                elif rem == 0.0 and speed < 0.0:
                    sample_t = dur
                    rev_leg = False
                    velocity = speed
                else:
                    sample_t = _clamp(dur - rem, 0.0, dur)
                    rev_leg = True
                    velocity = -speed
        else:
            var phase = period - clamped if self.ping_reverse_leg else clamped
            var raw = phase + dt * speed
            var next_phase = rem_euclid(raw, period) if isfinite(raw) else rem_euclid(phase, period)
            if next_phase <= dur:
                var flip = (abs(next_phase - dur) <= 1e-9 and speed > 0.0) or (next_phase <= 1e-9 and speed < 0.0)
                sample_t = next_phase
                rev_leg = False
                velocity = -speed if flip else speed
            else:
                sample_t = _clamp(period - next_phase, 0.0, dur)
                rev_leg = True
                velocity = -speed
        self.clip_t = sample_t
        self.ping_reverse_leg = rev_leg
        return PlaybackSample(sample_t, True, velocity, abs(sample_t - dur) <= 1e-9)
