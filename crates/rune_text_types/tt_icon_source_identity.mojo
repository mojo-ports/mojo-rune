# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Static pointer and dynamic generation identity for icon sources."""
from rune_text_types.tt_icon_data import IconCacheKey


union IconSourceIdentity(Copyable, ImplicitlyCopyable, Equatable):
    case Static(UInt)
    case Dynamic(UInt64)

    def cache_key(self) -> IconCacheKey:
        match self:
            case IconSourceIdentity.Static(address):
                return IconCacheKey.Static(address)
            case IconSourceIdentity.Dynamic(generation):
                return IconCacheKey.Dynamic(generation)

    def same_identity(self, other: Self) -> Bool:
        match self:
            case IconSourceIdentity.Static(address):
                match other:
                    case IconSourceIdentity.Static(other_address):
                        return address == other_address
                    case _:
                        return False
            case IconSourceIdentity.Dynamic(generation):
                match other:
                    case IconSourceIdentity.Dynamic(other_generation):
                        return generation == other_generation
                    case _:
                        return False
