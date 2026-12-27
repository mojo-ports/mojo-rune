# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_owned_icon_content import OwnedIconContent


def main():
    var views: List[Float32] = [
        24.0, 25.0, 0.0, -0.0,
        bitcast[DType.float32](UInt32(0x7FC00001)),
        bitcast[DType.float32](UInt32(0xFFC00002)),
    ]
    var base = OwnedIconContent("star", views[0], "<path/>")
    for i in range(len(views)):
        var same_name = OwnedIconContent("star", views[i], "<path/>")
        print("view", i, UInt8(base.same_content(same_name)))
    print("name", UInt8(base.same_content(OwnedIconContent("other", 24.0, "<path/>"))))
    print("body", UInt8(base.same_content(OwnedIconContent("star", 24.0, "<circle/>"))))
