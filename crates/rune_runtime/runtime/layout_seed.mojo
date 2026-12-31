# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/runtime/layout_seed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A launch's first view given what the last launch's view read from layout.

The seed types (`LayoutSeed`, `Seeded`) live in `runtime/shared_types_90_3.mojo`. This module
holds the transitions of `Seeded` that the Rust `RuntimeCore` methods perform, as free functions
over the state, so they need no runtime. Rust's `layout_seed` / `first_layout_seed` getters, the
zoom application and the `layout.seed.*` marks belong to the runtime that owns the state.
"""

from rune_runtime.runtime.shared_types_90_3 import LayoutSeed, Seeded


def seed_offer(mut seeded: Seeded, commits: Int, var seed: LayoutSeed):
    """Before the first commit, offers `seed` for the first view's layout reads.

    Does nothing after the first commit, or when a seed already past the offer is in place.
    """
    if commits != 0:
        return
    match seeded:
        case Seeded.No():
            seeded = Seeded.Offered(seed^)
        case Seeded.Offered(_):
            seeded = Seeded.Offered(seed^)
        case _:
            pass


def seed_take(
    mut seeded: Seeded,
    commits: Int,
    viewport_w: Float32,
    viewport_h: Float32,
    scale: Float32,
) -> Optional[LayoutSeed]:
    """As the first commit measures: takes the offered seed when it fits this viewport and scale.

    Returns the seed whose rects the first view's reads should be given, and sets `seeded` to
    `Given`. Returns None, leaving `seeded` as `No` when nothing usable was offered: the seed was
    for another viewport or scale, had no rects, or the commit is past the first.
    """
    if commits > 0:
        return None
    match seeded:
        case Seeded.Offered(s):
            var offered = s.copy()
            seeded = Seeded.No()
            if not _seed_fits(offered, viewport_w, viewport_h, scale):
                return None
            seeded = Seeded.Given()
            return Optional[LayoutSeed](offered^)
        case _:
            return None


def _seed_fits(seed: LayoutSeed, viewport_w: Float32, viewport_h: Float32, scale: Float32) -> Bool:
    """True when `seed` was read at this scale and viewport, and has rects to give."""
    return (
        seed.scale == scale
        and abs(seed.viewport_w - viewport_w) < 0.01
        and abs(seed.viewport_h - viewport_h) < 0.01
        and len(seed.rects) > 0
    )


def seed_is_given(seeded: Seeded) -> Bool:
    """True while the first view's reads hold a seed's rects that no layout stands behind yet."""
    match seeded:
        case Seeded.Given():
            return True
        case _:
            return False


def seed_is_unchecked(seeded: Seeded) -> Bool:
    """True when the first commit's layout has yet to check a seed's rects."""
    return seed_is_given(seeded)


def seed_checked(mut seeded: Seeded) -> Bool:
    """The first commit's layout checked the seed's rects. Returns True when the state moved to `Checked`.

    Callers emit `layout.seed.held` or `layout.seed.moved` from the agreement, as Rust does.
    """
    if not seed_is_given(seeded):
        return False
    seeded = Seeded.Checked()
    return True
