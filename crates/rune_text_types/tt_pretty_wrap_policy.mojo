# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit per-owner storage for the pretty-wrap setting."""


@fieldwise_init
struct PrettyWrapPolicy(Copyable, ImplicitlyCopyable):
    var enabled: Bool

    @staticmethod
    def default() -> PrettyWrapPolicy:
        return PrettyWrapPolicy(False)

    def set_pretty_wrap(mut self, on: Bool):
        self.enabled = on

    def pretty_wrap(self) -> Bool:
        return self.enabled
