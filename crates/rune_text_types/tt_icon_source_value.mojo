# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Static/dynamic icon source projections with explicit caller-owned identities."""
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_types.tt_icon_view_box import ViewBox
from rune_text_types.tt_owned_icon_value import OwnedIconValue


union IconSourceValue(Movable):
    case Static(UInt, Icon)
    case Dynamic(OwnedIconValue)

    def is_static(self) -> Bool:
        match self:
            case IconSourceValue.Static(_, _):
                return True
            case _:
                return False

    def is_dynamic(self) -> Bool:
        return not self.is_static()

    def same_identity(self, other: Self) -> Bool:
        match self:
            case IconSourceValue.Static(address, _):
                match other:
                    case IconSourceValue.Static(other_address, _):
                        return address == other_address
                    case _:
                        return False
            case IconSourceValue.Dynamic(icon):
                match other:
                    case IconSourceValue.Dynamic(other_icon):
                        return icon.id() == other_icon.id()
                    case _:
                        return False

    def cache_key(self) -> IconCacheKey:
        match self:
            case IconSourceValue.Static(address, _):
                return IconCacheKey.Static(address)
            case IconSourceValue.Dynamic(icon):
                return IconCacheKey.Dynamic(icon.id())

    def view(self) -> Float32:
        match self:
            case IconSourceValue.Static(_, icon):
                return icon.view
            case IconSourceValue.Dynamic(icon):
                return icon.view()

    def name(self) -> String:
        match self:
            case IconSourceValue.Static(_, icon):
                return String(icon.name)
            case IconSourceValue.Dynamic(icon):
                return String(icon.name())

    def body(self) -> String:
        match self:
            case IconSourceValue.Static(_, icon):
                return String(icon.body)
            case IconSourceValue.Dynamic(icon):
                return String(icon.body())

    def view_box(self) -> Optional[ViewBox]:
        match self:
            case IconSourceValue.Static(_, icon):
                return icon.view_box()
            case IconSourceValue.Dynamic(icon):
                return icon.view_box()
