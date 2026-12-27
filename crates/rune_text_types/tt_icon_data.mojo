# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Borrowed icon geometry and tagged icon cache identities."""
from std.hash import Hashable, Hasher
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_view_box import ViewBox, resolve


@fieldwise_init
struct IconData[name_origin: ImmOrigin = ImmStaticOrigin, body_origin: ImmOrigin = ImmStaticOrigin](
    Copyable, ImplicitlyCopyable,
):
    var name: StringSpan[Self.name_origin]
    var view: Float32
    var body: StringSpan[Self.body_origin]

    @staticmethod
    def from_icon(icon: Icon) -> IconData[ImmStaticOrigin, ImmStaticOrigin]:
        return IconData[ImmStaticOrigin, ImmStaticOrigin](icon.name, icon.view, icon.body)

    def view_box(self) -> Optional[ViewBox]:
        return resolve(self.body, self.view)


union IconCacheKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    case Static(UInt)
    case Dynamic(UInt64)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case IconCacheKey.Static(left):
                match other:
                    case IconCacheKey.Static(right):
                        return left == right
                    case _:
                        return False
            case IconCacheKey.Dynamic(left):
                match other:
                    case IconCacheKey.Dynamic(right):
                        return left == right
                    case _:
                        return False

    def __hash__[H: Hasher](self, mut hasher: H):
        match self:
            case IconCacheKey.Static(address):
                UInt8(0).__hash__(hasher)
                address.__hash__(hasher)
            case IconCacheKey.Dynamic(generation):
                UInt8(1).__hash__(hasher)
                generation.__hash__(hasher)
