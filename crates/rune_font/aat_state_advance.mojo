# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT state-machine cursor advancement with the upstream end-of-text transition cap."""

@fieldwise_init
struct AatAdvanceResult(Copyable, ImplicitlyCopyable):
    var state: UInt16
    var index: UInt32
    var eot_steps: UInt8
    var advanced: Bool


def aat_advance_state(
    state: UInt16,
    index: UInt32,
    eot_steps: UInt8,
    new_state: UInt16,
    dont_advance: Bool,
    is_eot: Bool,
) -> AatAdvanceResult:
    var result = AatAdvanceResult(state, index, eot_steps, False)
    if is_eot:
        if not dont_advance or new_state == state or eot_steps >= 8:
            return result
        result.eot_steps += 1
    elif not dont_advance:
        result.index += 1
    result.state = new_state
    result.advanced = True
    return result
