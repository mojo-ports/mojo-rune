# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_text_stage import TextStage


def main():
    for stage in [TextStage.Shape, TextStage.GlyphAtlas, TextStage.Warm, TextStage.SystemFallback]:
        print(stage.label())
