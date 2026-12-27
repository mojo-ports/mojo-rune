# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/highlight_key.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.hash import hash
from std.memory import ArcPointer
from rune_text_types.tt_highlight_key import HighlightKey


def main():
    var parts: List[String] = ["x", "é", "𐀀", "😊", "\x00", "न", "a", "\u0301", " "]
    var state = UInt64(4403)
    var previous = HighlightKey()
    for case_id in range(4096):
        var input = String()
        for _ in range(case_id % 48):
            state = state * 6364136223846793005 + 1
            input += parts[Int((state >> 32) % UInt64(len(parts)))]
        var key = HighlightKey.new(input)
        var cloned = key.copy()
        var shared = HighlightKey.from_shared(ArcPointer(input.copy()))
        var out = String(case_id) + "|" + String(len(key)) + "|" + String(key.heap_bytes())
        out += "|" + String(Int(key < previous)) + "|" + String(Int(key == previous))
        out += "|" + String(Int(hash(key) == hash(input)))
        out += "|" + String(Int(key == cloned and key == shared))
        out += "|"
        for byte in key.as_str().as_bytes():
            out += String(byte) + ","
        print(out)
        previous = key^
