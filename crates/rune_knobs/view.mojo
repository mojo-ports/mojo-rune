# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/view.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure hit-test half of the knobs view.

Only `region_at` is ported: the smallest region under a point. The layer, inline, head, tool
and actions builders need `rune::El` (step 129.68), `KnobsLens` (step 150.3), `Knobs` and the
rows helpers (step 150.5), so they are deferred to later parts of this crate."""


@fieldwise_init
struct Rect(Copyable, ImplicitlyCopyable):
    """A region's rectangle in window points: top-left x and y, then width and height."""
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32


def region_at(names: List[String], rects: List[Rect], x: Float32, y: Float32) -> String:
    """The name of the smallest region containing (x, y), or "" when none does.

    `names[i]` is the region whose rectangle is `rects[i]`. Ties keep the earlier region, as
    `min_by` does in the Rust original."""
    var best = -1
    var best_area = Float32(0.0)
    for i in range(len(rects)):
        var r = rects[i]
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h:
            var area = r.w * r.h
            if best < 0 or area < best_area:
                best = i
                best_area = area
    if best < 0:
        return String("")
    return names[best]


# Deferred (each needs imports that are not in the port yet):
# - layer, closed_overlay, overlay, inline, inline_inner: need rune::El (129.68), KnobsLens (150.3) and Knobs (150.5).
# - actions, actions_inner, ActionSource: need dyn trait objects, which Mojo 1.3 lacks; redesign needed.
# - tool: takes impl Fn closures, which Mojo 1.3 lacks; redesign needed. Also needs rune::El (129.68).
# - head, floating_head, floating_panel, body_floating, inline_body: need rune::El (129.68), KnobsLens (150.3) and rows (150.5).
