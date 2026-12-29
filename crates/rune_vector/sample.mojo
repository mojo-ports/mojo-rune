# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/player/sample.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Partial port of `lottie/player/sample.rs`: the pure helpers of the playback step.

Ported: `EPS` (from `lottie/player.rs`), `sample_progress` (`make_step`'s progress math),
`sample_changed` (`record_sample`'s change test), `hold_wake` (`compute_hold_wake`), and the
`LottiePlayer` sampling methods `sample_shape`, `sample_into`, `sample_shape_in`, `sample_into_in`,
`sync_live_shape`, `sync_live_shape_in`, `step_and_sync`.

Deviations: Mojo has no `impl` blocks across modules, so the `LottiePlayer` methods are free functions
taking the player as their first argument. `sample_into*` take and return the `Shape` (see
`VectorScene.sample_into_at`). `sync_live_shape*` replaces upstream's `LiveShape::update(closure)` with
`take_spare()`, sample, `set()`.

Deferred: `step`, `step_inner`, `record_sample`, `make_step`, `step_with_progress` are methods already
on `LottiePlayer` (lottie/player/mod.mojo, 78.10) and are not repeated here.
"""
from std.math import isfinite

from rune_motion.playback import AnimLoop
from rune_shape.live import LiveShape
from rune_shape.shape import Shape
from rune_vector.lottie.player.mod import LottiePlayer, LottieStep
from rune_vector.scene import VectorFit
from rune_vector.track import TrackActivity

comptime V2 = SIMD[DType.float32, 2]

comptime EPS: Float64 = 1e-9


def sample_progress(sample_t: Float64, win_start: Float64, win_end: Float64) -> Float32:
    """Normalized progress of `sample_t` in the active window, clamped to `[0, 1]`; `0` when the window is empty."""
    var dur = max(win_end - win_start, 0.0)
    if dur <= EPS:
        return 0.0
    var p = (sample_t - win_start) / dur
    return Float32(min(max(p, 0.0), 1.0))


def sample_changed(
    has_prev: Bool, prev_t: Float64, prev_hold: Bool, sample_t: Float64, hold_end: Bool
) -> Bool:
    """True when a sample differs from the previous one (or there is none yet)."""
    if not has_prev:
        return True
    return abs(sample_t - prev_t) > EPS or hold_end != prev_hold


def hold_wake(
    activity: TrackActivity,
    loop_mode: AnimLoop,
    sample_t: Float64,
    velocity: Float64,
    win_start: Float64,
    win_end: Float64,
    now: Float64,
) -> Optional[Float64]:
    """Next wall-clock time the player must wake for a scene at `sample_t`, or `None` when it can rest.

    `activity` is the scene's `activity_at(sample_t, forward)` result, with `forward = velocity > 0`.
    """
    var speed = abs(velocity)
    if not isfinite(speed) or speed <= EPS:
        return None
    var forward = velocity > 0.0
    if activity.kind == 2:
        return Optional[Float64](now)
    if activity.kind == 1:
        var clamped = min(max(activity.until, win_start), win_end)
        var delta: Float64
        if forward:
            delta = max(clamped - sample_t, 0.0)
        else:
            delta = max(sample_t - clamped, 0.0)
        return Optional[Float64](now + delta / speed)
    # Static activity: the loop mode decides when the next boundary is.
    if loop_mode == AnimLoop.Once:
        # Wake right at the window boundary so completion fires accurately.
        var delta_once: Float64
        if forward:
            delta_once = max(win_end - sample_t, 0.0)
        else:
            delta_once = max(sample_t - win_start, 0.0)
        if delta_once <= EPS:
            return None
        return Optional[Float64](now + delta_once / speed)
    if win_end - win_start <= EPS:
        return None
    var delta_loop: Float64
    if forward:
        delta_loop = max(win_end - sample_t, 0.0)
    else:
        delta_loop = max(sample_t - win_start, 0.0)
    return Optional[Float64](now + delta_loop / speed)


def sample_into(player: LottiePlayer, var out: Shape) -> Shape:
    """Clears `out` and samples at the player's current position."""
    var st = player.current_sample_state()
    return player.anim.scene.sample_into_at(st[0], st[1], out^)


def sample_shape(player: LottiePlayer) -> Shape:
    return sample_into(player, Shape())


def sample_into_in(player: LottiePlayer, viewport: V2, fit: VectorFit, var out: Shape) -> Shape:
    """Clears `out` and samples at the player's current position fitted into `viewport`."""
    var st = player.current_sample_state()
    return player.anim.scene.sample_into_in(viewport, st[0], st[1], fit, out^)


def sample_shape_in(player: LottiePlayer, viewport: V2, fit: VectorFit) -> Shape:
    return sample_into_in(player, viewport, fit, Shape())


def sync_live_shape(player: LottiePlayer, mut live: LiveShape) -> Bool:
    """Evaluates the current frame into the spare buffer of `live`; True when the value changed."""
    var st = player.current_sample_state()
    var next = player.anim.scene.sample_into_at(st[0], st[1], live.take_spare())
    return live.set(next^)


def sync_live_shape_in(
    player: LottiePlayer, mut live: LiveShape, viewport: V2, fit: VectorFit
) -> Bool:
    var st = player.current_sample_state()
    var next = player.anim.scene.sample_into_in(viewport, st[0], st[1], fit, live.take_spare())
    return live.set(next^)


def step_and_sync(
    mut player: LottiePlayer, now: Float64, reduced_motion: Bool, visible: Bool, mut live: LiveShape
) -> LottieStep:
    """Advances the player and syncs `live` only when the step changed the sample."""
    var step = player.step(now, reduced_motion, visible)
    if step.changed:
        _ = sync_live_shape(player, live)
    return step
