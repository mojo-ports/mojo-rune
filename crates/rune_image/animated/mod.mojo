# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/animated/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Animated images: the parts of animated/mod.rs ported so far (part 79.1).

Ported: `at_ends`, the eager budget helpers (`BUDGET`, `eager_frame_bytes`,
`eager_animation_budget`, `fits_eager_budget`) and `EagerMotion` (the data only).

Not ported here yet: `Motion` and its `Stream` variant (they need `StreamMotion`, parts 79.4 to
79.6), `ReconstructedFrame`, `AnimatedDecode`, the `Kind` tag and the decode entry points (79.5).
"""

from rune_image.decoded import MipChain
from rune_image.limits import ImageLimits


comptime BUDGET: Int = 256 << 20
"""Decoded pixels the frames of one eager animation may take, mips included (Rust `BUDGET`)."""


def eager_frame_bytes(width: Int, height: Int) -> Int:
    """Approximate CPU bytes retained by one frame's mip chain (`w * h * 4 * 4/3`), at least 1."""
    var b = width * height * 16 // 3
    return b if b > 1 else 1


def eager_animation_budget(limits: ImageLimits) -> Int:
    """Maximum total bytes an eager animation may retain under `limits`."""
    var cap = min(BUDGET, limits.max_alloc)
    if limits.has_stream_animations_over:
        return min(limits.stream_animations_over_v, cap)
    return cap


def fits_eager_budget(frame_count: Int, per_frame: Int, eager_budget: Int) -> Bool:
    """Whether `frame_count` frames of `per_frame` bytes fit within `eager_budget` (Rust
    `saturating_mul` then `<=`; equal to `frame_count <= eager_budget // per_frame` for
    non-negative inputs)."""
    if per_frame == 0:
        return eager_budget >= 0
    return frame_count <= eager_budget // per_frame


@fieldwise_init
struct EagerMotion(Movable):
    """Rust `EagerMotion`: frames 1.. as mip chains (frame 0 lives in `Decoded.mips`), cumulative
    end times in seconds for each frame (the last is one play's length), and the play count
    (`None` loops forever)."""

    var frames: List[MipChain]
    var ends: List[Float64]
    var plays: Optional[Int]


def at_ends(ends: List[Float64], plays: Optional[Int], t: Float64) -> Tuple[Int, Optional[Float64]]:
    """Frame index at `t` seconds after playback started, and when (on the same clock) the next
    frame shows; `None` once the last play has ended. `ends` holds cumulative frame end times."""
    var last = len(ends) - 1
    var period = ends[last]
    var play = Float64(Int(max(t, 0.0) / period))
    if plays:
        if play >= Float64(plays.value()):
            return (last, Optional[Float64]())
    var within = max(t, 0.0) - play * period
    # partition_point(|&end| end <= within): ends are sorted, so count the prefix.
    var i = 0
    while i < len(ends) and ends[i] <= within:
        i += 1
    if i > last:
        i = last
    return (i, Optional[Float64](play * period + ends[i]))
