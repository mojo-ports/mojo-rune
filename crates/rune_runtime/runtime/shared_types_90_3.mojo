# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/runtime/layout_seed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of part 90.3: the layout seed a launch's first view is given, and where it stands.

`LayoutRect` is `Option<[f32; 4]>` from the Rust `LayoutSeed::rects`: `has_rect` False is the
`None` of a key that had no element.
"""


struct LayoutRect(Copyable, ImplicitlyCopyable, Movable):
    """One rect `[x, y, w, h]` a view read, or no rect when `has_rect` is False."""

    var has_rect: Bool
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32

    def __init__(out self, has_rect: Bool, x: Float32, y: Float32, w: Float32, h: Float32):
        self.has_rect = has_rect
        self.x = x
        self.y = y
        self.w = w
        self.h = h


struct LayoutRead(Copyable, Movable):
    """A layout key the view read, and its rect (`LayoutRect`), ordered by key."""

    var key: String
    var rect: LayoutRect

    def __init__(out self, var key: String, rect: LayoutRect):
        self.key = key^
        self.rect = rect


struct LayoutSeed(Copyable, Movable):
    """What a window's first view read from layout, to give to the first view of its next launch.

    Plain data: an app can keep it wherever it keeps the window's state.
    """

    var viewport_w: Float32
    var viewport_h: Float32
    var scale: Float32
    var zoom: Float32
    var rects: List[LayoutRead]

    def __init__(
        out self,
        viewport_w: Float32,
        viewport_h: Float32,
        scale: Float32,
        zoom: Float32,
        var rects: List[LayoutRead],
    ):
        self.viewport_w = viewport_w
        self.viewport_h = viewport_h
        self.scale = scale
        self.zoom = zoom
        self.rects = rects^


union Seeded(Copyable, Movable):
    """Where a runtime's seed stands.

    `No`: none was offered, or the one offered was for another viewport.
    `Offered`: offered, for the first commit to take.
    `Given`: the first view is given its rects; layout hasn't checked them yet.
    `Checked`: the first commit's layout checked them.
    """

    case No()
    case Offered(LayoutSeed)
    case Given()
    case Checked()
