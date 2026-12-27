# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/profile.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit hook storage and scopes for text profiling stages."""
from rune_text_types.tt_text_stage import TextStage, Token

comptime LegacyEnter = def() thin -> Token
comptime LegacyExit = def(Token) thin -> Token
comptime StageEnter = def(TextStage) thin -> Token
comptime StageExit = def(TextStage, Token) thin -> Token


def _zero_legacy_enter() -> Token:
    return UInt64(0)

def _zero_legacy_exit(token: Token) -> Token:
    return UInt64(0)

def _zero_stage_enter(stage: TextStage) -> Token:
    return UInt64(0)

def _zero_stage_exit(stage: TextStage, token: Token) -> Token:
    return UInt64(0)


@fieldwise_init
struct ProfileScope(Copyable, ImplicitlyCopyable):
    var active: Bool
    var is_stage: Bool
    var stage: TextStage
    var token: Token
    var legacy_exit: LegacyExit
    var stage_exit: StageExit

    def close(self) -> Token:
        if not self.active:
            return UInt64(0)
        if self.is_stage:
            return self.stage_exit(self.stage, self.token)
        return self.legacy_exit(self.token)


@fieldwise_init
struct TextProfileHooks(Copyable, ImplicitlyCopyable):
    var has_legacy: Bool
    var legacy_enter: LegacyEnter
    var legacy_exit: LegacyExit
    var has_stage: Bool
    var stage_enter: StageEnter
    var stage_exit: StageExit

    @staticmethod
    def default() -> TextProfileHooks:
        return TextProfileHooks(
            False, _zero_legacy_enter, _zero_legacy_exit,
            False, _zero_stage_enter, _zero_stage_exit,
        )

    def set_legacy(mut self, enter: LegacyEnter, exit: LegacyExit):
        self.has_legacy = True
        self.legacy_enter = enter
        self.legacy_exit = exit

    def set_stage(mut self, enter: StageEnter, exit: StageExit):
        self.has_stage = True
        self.stage_enter = enter
        self.stage_exit = exit

    def enter_shape(self) -> ProfileScope:
        if self.has_stage:
            var token = self.stage_enter(TextStage.Shape)
            return ProfileScope(
                token != 0, True, TextStage.Shape, token, self.legacy_exit, self.stage_exit,
            )
        if self.has_legacy:
            var token = self.legacy_enter()
            return ProfileScope(
                token != 0, False, TextStage.Shape, token, self.legacy_exit, self.stage_exit,
            )
        return ProfileScope(
            False, False, TextStage.Shape, UInt64(0), self.legacy_exit, self.stage_exit,
        )

    def enter_stage(self, stage: TextStage) -> ProfileScope:
        if not self.has_stage:
            return ProfileScope(
                False, True, stage, UInt64(0), self.legacy_exit, self.stage_exit,
            )
        var token = self.stage_enter(stage)
        return ProfileScope(
            token != 0, True, stage, token, self.legacy_exit, self.stage_exit,
        )
