# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

@fieldwise_init
struct Os2Metadata(Copyable):
    var weight_class: Optional[UInt16]
    var monospace: Bool


def read_os2_metadata(table: List[UInt8]) -> Os2Metadata:
    var weight = Optional[UInt16]()
    if len(table) >= 6:
        var raw = (UInt16(table[4]) << UInt16(8)) | UInt16(table[5])
        if raw >= 1 and raw <= 1000:
            if raw < 100:
                weight = Optional[UInt16](100)
            elif raw > 900:
                weight = Optional[UInt16](900)
            else:
                weight = Optional[UInt16](raw)
    var monospace = len(table) >= 42 and table[32] == UInt8(2) and table[35] == UInt8(9)
    return Os2Metadata(weight, monospace)
