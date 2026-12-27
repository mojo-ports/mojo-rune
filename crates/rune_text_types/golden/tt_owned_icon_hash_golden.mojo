# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_owned_icon_hash import owned_icon_content_hash

def main():
    var entries: List[Tuple[String, Float32, String]] = [
        ("", Float32(0.0), ""),
        ("star", Float32(24.0), "<path/>"),
        ("star", Float32(-0.0), "🌙"),
        ("a fairly long icon family name", Float32(17.5), "<svg viewBox=\"0 0 32 32\"><path d=\"M0 0L32 32\"/></svg>"),
        ("a", bitcast[DType.float32](UInt32(0x7FC00001)), "x"),
        ("a", bitcast[DType.float32](UInt32(0xFFC00002)), "x"),
    ]
    for entry in entries:
        print(owned_icon_content_hash(entry[0], entry[1], entry[2]))
