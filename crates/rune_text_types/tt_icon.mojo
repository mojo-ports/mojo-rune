# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Static SVG icon descriptors."""
from rune_text_types.tt_icon_view_box import ViewBox, resolve


@fieldwise_init
struct Icon(Copyable, ImplicitlyCopyable):
    var name: StaticString
    var view: Float32
    var body: StaticString

    @staticmethod
    def svg(name: StaticString, body: StaticString) -> Icon:
        return Icon(name, 0.0, body)

    def view_box(self) -> Optional[ViewBox]:
        return resolve(self.body, self.view)


enum Facing(Copyable, ImplicitlyCopyable, Equatable):
    case Upright
    case Mirrored


enum IconKind(Copyable, ImplicitlyCopyable, Equatable):
    case Mono
    case AnimatedMono
    case Color
