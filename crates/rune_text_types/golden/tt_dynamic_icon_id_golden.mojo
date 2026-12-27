# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_dynamic_icon_id import DynamicIconId


def main():
    for slot in [UInt32(0), UInt32(7), UInt32.max]:
        for generation in [UInt64(1), UInt64(2), UInt64.max]:
            var id = DynamicIconId.from_raw(slot, generation).value()
            print(id.slot(), id.generation())
            var same = DynamicIconId.from_raw(slot, generation).value()
            print(UInt8(id == same))
            var next_generation = generation + UInt64(1) if generation < UInt64.max else generation - UInt64(1)
            var other = DynamicIconId.from_raw(slot, next_generation).value()
            print(UInt8(id == other))
    print(UInt8(Bool(DynamicIconId.from_raw(UInt32(9), UInt64(0)))))
