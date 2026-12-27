# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_profile_hooks import TextProfileHooks
from rune_text_types.tt_text_stage import TextStage, Token

def legacy_enter() -> Token:
    return UInt64(8)

def legacy_exit(token: Token) -> Token:
    return token + UInt64(900)

def stage_enter(stage: TextStage) -> Token:
    if stage == TextStage.Warm:
        return UInt64(0)
    return UInt64(11) if stage == TextStage.Shape else UInt64(12)

def stage_exit(stage: TextStage, token: Token) -> Token:
    var stage_id: UInt64
    match stage:
        case TextStage.Shape:
            stage_id = 1
        case TextStage.GlyphAtlas:
            stage_id = 2
        case TextStage.Warm:
            stage_id = 3
        case TextStage.SystemFallback:
            stage_id = 4
    return stage_id * UInt64(1000) + token

def main():
    var hooks = TextProfileHooks.default()
    hooks.set_legacy(legacy_enter, legacy_exit)
    hooks.set_stage(stage_enter, stage_exit)
    print("stage-shape", hooks.enter_shape().close())
    print("zero-token", hooks.enter_stage(TextStage.Warm).close())
    print("stage-atlas", hooks.enter_stage(TextStage.GlyphAtlas).close())
    print("stage-system", hooks.enter_stage(TextStage.SystemFallback).close())
    var legacy = TextProfileHooks.default()
    legacy.set_legacy(legacy_enter, legacy_exit)
    print("legacy-shape", legacy.enter_shape().close())
    print("no-stage-hook", legacy.enter_stage(TextStage.Shape).close())
    print("no-hook", TextProfileHooks.default().enter_shape().close())
