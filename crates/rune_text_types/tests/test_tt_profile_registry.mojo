# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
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

def test_first_registration_wins_for_each_hook_kind() raises:
    var registry = ProfileHookRegistry.default()
    registry.set_phase_once(legacy_first, legacy_exit)
    registry.set_phase_once(legacy_later, legacy_exit)
    registry.set_stage_once(stage_first, stage_exit)
    registry.set_stage_once(stage_later, stage_exit)
    assert_equal(registry.enter_shape().close(), UInt64(1005))
    assert_equal(registry.enter_stage(TextStage.Warm).close(), UInt64(1005))

def test_phase_registration_remains_available_without_stage_hook() raises:
    var registry = ProfileHookRegistry.default()
    registry.set_phase_once(legacy_first, legacy_exit)
    assert_equal(registry.enter_shape().close(), UInt64(103))
    assert_equal(registry.enter_stage(TextStage.Shape).close(), UInt64(0))

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
