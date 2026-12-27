# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.hash import hash
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script
from rune_text_types.tt_script_tag import ScriptTag


def _next(mut state: UInt64, modulus: UInt64) -> UInt8:
    state = state * 6364136223846793005 + 1
    return UInt8((state >> 32) % modulus)


def _text(tag: ByteTag) -> String:
    return String(tag[0]) + "," + String(tag[1]) + "," + String(tag[2]) + "," + String(tag[3])


def _parsed(text: StringSpan) -> String:
    var tagged = ScriptTag.parse(text)
    if tagged:
        return _text(tagged.value().as_bytes())
    return "-"


def main():
    var state = UInt64(44)
    var previous = ScriptTag.new(ByteTag(0, 0, 0, 0))
    for case_id in range(4096):
        var raw = ByteTag(76, 65, 84, 110)
        if case_id < 1024:
            raw[case_id // 256] = UInt8(case_id % 256)
        else:
            for i in range(4):
                var b = _next(state, UInt64(256 if case_id % 2 == 0 else 52))
                if case_id % 2 != 0:
                    b += UInt8(65 if b < 26 else 71)
                raw[i] = b
        var tag = ScriptTag.new(raw)
        var from_script = ScriptTag.from_script(Script.from_bytes(raw))
        var parsed = String("-")
        if raw[0] < 128 and raw[1] < 128 and raw[2] < 128 and raw[3] < 128:
            var ascii = String()
            for i in range(4):
                ascii += chr(Int(raw[i]))
            parsed = _parsed(ascii)
        print(case_id, _text(tag.as_bytes()), _text(tag.to_script().to_bytes()),
              Int(tag < previous), Int(tag == previous), Int(tag == from_script),
              Int(hash(tag) == hash(from_script)), parsed)
        previous = tag
    var inputs: List[String] = ["", "a", "Arabx", "LéA", "漢a", "KLat", "\x00LAT", " LaT", "ARAB\n"]
    for entry in inputs:
        print(_parsed(entry))
