# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Atomic text chips, bare inline icons, and baseline-aligned replacement images."""
from rune_core.color import Color
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_span import PillMetrics


@fieldwise_init
struct Replace(Copyable, ImplicitlyCopyable, Equatable):
    """Geometry for a label-replacing image in points."""
    var width: Float32
    var ascent: Float32
    var descent: Float32
    var rise: Float32
    var bleed: Float32


@fieldwise_init
struct BareIcon[P: Copyable & Deinitable](Copyable):
    """Geometry and accessibility text for an inline icon without a chip."""
    var size: Float32
    var gap: Float32
    var radius: Float32
    var image: Optional[Self.P]
    var replace: Optional[Replace]
    var label: Optional[String]
    var help: Optional[String]


@fieldwise_init
struct PillChip[P: Copyable & Deinitable](Copyable):
    """An atomic text range with optional chip styling and a leading visual."""
    var start: UInt32
    var end: UInt32
    var icon: Optional[Icon]
    var icon_anim_rate: Optional[AnimRate]
    var icon_playback: Optional[AnimPlayback]
    var image: Optional[Self.P]
    var bg: Optional[Color]
    var fg: Optional[Color]
    var ring: Optional[Tuple[Color, Float32]]
    var radius: Optional[Float32]
    var pad_x: Optional[Float32]
    var margin_x: Optional[Float32]
    var bare: Optional[BareIcon[Self.P]]

    def __init__(out self, start: UInt32, end: UInt32):
        self.start = start
        self.end = end
        self.icon = None
        self.icon_anim_rate = None
        self.icon_playback = None
        self.image = None
        self.bg = None
        self.fg = None
        self.ring = None
        self.radius = None
        self.pad_x = None
        self.margin_x = None
        self.bare = None

    def has_image(self) -> Bool:
        return Bool(self.image) or (Bool(self.bare) and Bool(self.bare.value().image))

    def has_lead_visual(self) -> Bool:
        return Bool(self.icon) or Bool(self.image)

    def metrics(self, base: PillMetrics) -> PillMetrics:
        return base.for_chip(self.margin_x, self.pad_x)
