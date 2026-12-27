# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text subsystem profiling stage names and opaque hook tokens."""

comptime Token = UInt64


enum TextStage(Copyable, ImplicitlyCopyable, Equatable):
    case Shape
    case GlyphAtlas
    case Warm
    case SystemFallback

    def label(self) -> String:
        match self:
            case TextStage.Shape:
                return "Shape"
            case TextStage.GlyphAtlas:
                return "GlyphAtlas"
            case TextStage.Warm:
                return "Warm"
            case TextStage.SystemFallback:
                return "SystemFallback"
