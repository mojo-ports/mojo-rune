# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""First-registration-wins storage for text profiling hooks."""
from rune_text_types.tt_profile_hooks import LegacyEnter, LegacyExit, ProfileScope, StageEnter, StageExit, TextProfileHooks
from rune_text_types.tt_text_stage import TextStage


@fieldwise_init
struct ProfileHookRegistry(Copyable, ImplicitlyCopyable):
    var phase_installed: Bool
    var stage_installed: Bool
    var hooks: TextProfileHooks

    @staticmethod
    def default() -> ProfileHookRegistry:
        return ProfileHookRegistry(False, False, TextProfileHooks.default())

    def set_phase_once(mut self, enter: LegacyEnter, exit: LegacyExit):
        if not self.phase_installed:
            self.hooks.set_legacy(enter, exit)
            self.phase_installed = True

    def set_stage_once(mut self, enter: StageEnter, exit: StageExit):
        if not self.stage_installed:
            self.hooks.set_stage(enter, exit)
            self.stage_installed = True

    def enter_shape(self) -> ProfileScope:
        return self.hooks.enter_shape()

    def enter_stage(self, stage: TextStage) -> ProfileScope:
        return self.hooks.enter_stage(stage)
