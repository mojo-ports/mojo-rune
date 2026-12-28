# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_icon_source_identity import IconSourceIdentity


def main():
    var sources: List[IconSourceIdentity] = [
        IconSourceIdentity.Static(UInt(4)),
        IconSourceIdentity.Static(UInt(4)),
        IconSourceIdentity.Static(UInt(5)),
        IconSourceIdentity.Dynamic(UInt64(8)),
        IconSourceIdentity.Dynamic(UInt64(8)),
        IconSourceIdentity.Dynamic(UInt64(9)),
    ]
    for i in range(len(sources)):
        for j in range(len(sources)):
            print(i, j, UInt8(sources[i].same_identity(sources[j])))
