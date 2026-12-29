# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/control.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Element-facing handle `LottieControl` (78.10b) over `LottiePlayer`.

Deviations:
- Rust shares the player as `Arc<Mutex<LottiePlayer>>`. Mojo 1.3 has no threads here, so the
  control owns the player by value and its methods take `mut self`.
- The `Live` revision handle (`rev() -> &LiveRev`) is deferred: it needs `rune_core.live` wiring.
  `animation()` returns a copy of the `LottieAnimation`.
- `on_complete` is deferred: it takes a closure, which Mojo 1.3 in this port does not use.
- `sample_shape*` and `sync_live_shape*` are deferred to 78.12 (`lottie/player/sample.mojo`).
- The `rev()` counter of the player stands in for the `LiveRev` bump on `=> rev` forwarders.

Deferred tests: `lottie_control_completion_callback_live_rev_and_flat_hold_sleep` (closure, Live).
"""

from rune_motion.playback import AnimLoop
from rune_motion.rate import AnimRate
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.player.mod import LottiePlayer, LottieStep


struct LottieControl(Copyable):
    """Element-facing wrapper that forwards transport calls to its owned `LottiePlayer`."""

    var player: LottiePlayer

    def __init__(out self, var anim: LottieAnimation):
        self.player = LottiePlayer(anim^)

    def __init__(out self, var player: LottiePlayer):
        """Wraps an existing player (`LottieControl::from_player`)."""
        self.player = player^

    def animation(self) -> LottieAnimation:
        return self.player.animation()

    def play(mut self):
        self.player.play()

    def pause(mut self):
        self.player.pause()

    def stop(mut self):
        self.player.stop()

    def set_looping(mut self, looping: Bool):
        self.player.set_looping(looping)

    def set_loop_mode(mut self, mode: AnimLoop):
        self.player.set_loop_mode(mode)

    def set_speed(mut self, speed: Float32):
        self.player.set_speed(speed)

    def set_rate(mut self, rate: AnimRate):
        self.player.set_rate(rate)

    def set_fps(mut self, fps: Float32):
        self.player.set_fps(fps)

    def set_reduced_motion_frame(mut self, frame: Float64):
        self.player.set_reduced_motion_frame(frame)

    def seek_secs(mut self, secs: Float64):
        self.player.seek_secs(secs)

    def seek_frame(mut self, frame: Float64):
        self.player.seek_frame(frame)

    def seek_progress(mut self, progress: Float32):
        self.player.seek_progress(progress)

    def set_segment_frames(mut self, from_frame: Float64, to_frame: Float64):
        self.player.set_segment_frames(from_frame, to_frame)

    def clear_segment(mut self):
        self.player.clear_segment()

    def play_marker(mut self, name: String) -> Bool:
        return self.player.play_marker(name)

    def step(mut self, now: Float64, reduced_motion: Bool, visible: Bool) -> LottieStep:
        return self.player.step(now, reduced_motion, visible)

    def step_with_progress(
        mut self, progress: Float32, now: Float64, reduced_motion: Bool, visible: Bool
    ) -> LottieStep:
        return self.player.step_with_progress(progress, now, reduced_motion, visible)

    def is_playing(self) -> Bool:
        return self.player.is_playing()

    def is_looping(self) -> Bool:
        return self.player.is_looping()

    def is_completed(self) -> Bool:
        return self.player.is_completed()

    def speed(self) -> Float32:
        return self.player.speed()

    def current_frame(self) -> Float64:
        return self.player.current_frame()

    def position_secs(self) -> Float64:
        return self.player.position_secs()

    def progress(self) -> Float32:
        return self.player.progress()
