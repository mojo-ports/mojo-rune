# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/mod.rs (mod types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Animation playback boundary types: `AnimState` (motion state at a sampled time), `AnimatedQuad`
(output of `animated_icon_quad`) and `PlaybackInput` (controlled playback sampling inputs).

Deviations:
- `AnimState` is a payload union: `Moving`, `WaitingUntil(Float64)` and `Finished`. Rust's derived
  `PartialEq` is `__eq__`. The `f64` payload compares with IEEE `==`, as Rust does (NaN != NaN).
- `PlaybackInput::auto()` is the static `PlaybackInput.auto()`. `AnimPlayback.AUTO` is the static
  function `AnimPlayback.AUTO()` in rune_motion.
- The `#[cfg(doc)] use rune_motion::AnimRate` is not ported (doc-only import).
- `Debug` is not ported.
"""
from rune_motion.playback import AnimPlayback, PlaybackClock
from rune_text_raster.shared.atlas_quad import GlyphQuad


union AnimState(Copyable, ImplicitlyCopyable, Equatable):
    case Moving()
    case WaitingUntil(Float64)
    case Finished()

    def tag(self) -> Int:
        match self:
            case AnimState.Moving():
                return 0
            case AnimState.WaitingUntil(_):
                return 1
            case AnimState.Finished():
                return 2

    def __eq__(self, other: Self) -> Bool:
        if self.tag() != other.tag():
            return False
        match self:
            case AnimState.WaitingUntil(left):
                match other:
                    case AnimState.WaitingUntil(right):
                        return left == right
                    case _:
                        return False
            case _:
                return True


struct AnimatedQuad(Copyable, ImplicitlyCopyable):
    var quad: GlyphQuad
    var state: AnimState
    var changed: Bool
    """True when this call wrote or flipped the atlas slot."""

    def __init__(out self, quad: GlyphQuad, state: AnimState, changed: Bool):
        self.quad = quad
        self.state = state
        self.changed = changed


struct PlaybackInput(Copyable, ImplicitlyCopyable):
    var playback: AnimPlayback
    var clock: PlaybackClock
    var reduced_motion: Bool

    def __init__(out self, playback: AnimPlayback, clock: PlaybackClock, reduced_motion: Bool):
        self.playback = playback
        self.clock = clock
        self.reduced_motion = reduced_motion

    @staticmethod
    def auto() -> PlaybackInput:
        return PlaybackInput(AnimPlayback.AUTO(), PlaybackClock.new(), False)
