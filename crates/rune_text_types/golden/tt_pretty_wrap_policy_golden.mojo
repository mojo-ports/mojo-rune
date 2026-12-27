# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_pretty_wrap_policy import PrettyWrapPolicy


def main():
    var policy = PrettyWrapPolicy.default()
    print(UInt8(policy.pretty_wrap()))
    policy.set_pretty_wrap(True)
    print(UInt8(policy.pretty_wrap()))
    policy.set_pretty_wrap(True)
    print(UInt8(policy.pretty_wrap()))
    policy.set_pretty_wrap(False)
    print(UInt8(policy.pretty_wrap()))
