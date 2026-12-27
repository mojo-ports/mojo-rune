# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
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

def test_stage_hooks_override_legacy_and_zero_tokens_skip_exit() raises:
    var hooks = TextProfileHooks.default()
    hooks.set_legacy(legacy_enter, legacy_exit)
    hooks.set_stage(stage_enter, stage_exit)
    var shape = hooks.enter_shape()
    assert_equal(shape.close(), UInt64(1011))
    var zero = hooks.enter_stage(TextStage.Warm)
    assert_equal(zero.close(), UInt64(0))
    var atlas = hooks.enter_stage(TextStage.GlyphAtlas)
    assert_equal(atlas.close(), UInt64(2012))

def test_legacy_shape_scope_and_unconfigured_scope() raises:
    var hooks = TextProfileHooks.default()
    hooks.set_legacy(legacy_enter, legacy_exit)
    assert_equal(hooks.enter_shape().close(), UInt64(908))
    assert_equal(hooks.enter_stage(TextStage.Shape).close(), UInt64(0))
    assert_equal(TextProfileHooks.default().enter_shape().close(), UInt64(0))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
