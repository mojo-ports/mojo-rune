# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_profile_registry import ProfileHookRegistry
from rune_text_types.tt_profile_hooks import LegacyEnter, LegacyExit, StageEnter, StageExit
from rune_text_types.tt_text_stage import TextStage, Token

def legacy_first() -> Token:
    return UInt64(3)
def legacy_later() -> Token:
    return UInt64(90)
def legacy_exit(token: Token) -> Token:
    return token + UInt64(100)
def stage_first(stage: TextStage) -> Token:
    return UInt64(5)
def stage_later(stage: TextStage) -> Token:
    return UInt64(70)
def stage_exit(stage: TextStage, token: Token) -> Token:
    return token + UInt64(1000)

def main():
    var registry = ProfileHookRegistry.default()
    registry.set_phase_once(legacy_first, legacy_exit)
    registry.set_phase_once(legacy_later, legacy_exit)
    registry.set_stage_once(stage_first, stage_exit)
    registry.set_stage_once(stage_later, stage_exit)
    print("shape", registry.enter_shape().close())
    print("stage", registry.enter_stage(TextStage.Warm).close())
    var legacy = ProfileHookRegistry.default()
    legacy.set_phase_once(legacy_first, legacy_exit)
    legacy.set_phase_once(legacy_later, legacy_exit)
    print("legacy", legacy.enter_shape().close())
