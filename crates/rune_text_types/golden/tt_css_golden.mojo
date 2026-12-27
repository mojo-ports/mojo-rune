# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/css.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_css import (
    FontFamilyName,
    parse_css_feature_list,
    parse_css_features,
    parse_css_variation_list,
)


def _bytes(mut line: String, tag: ByteTag):
    for i in range(4):
        line += String(tag[i]) + ","


def _report(input: String) -> String:
    var result = String()
    for maybe in FontFamilyName.parse_css_list(input):
        if not maybe:
            result += "E;"
            continue
        match maybe.value():
            case FontFamilyName.Named(name):
                result += "N"
                for byte in name.as_bytes():
                    result += String(byte) + ","
            case FontFamilyName.Generic(family):
                result += "G" + String(family.index())
        result += ";"
    result += "|"
    for maybe in parse_css_feature_list(input):
        if maybe:
            var feature = maybe.value()
            _bytes(result, feature.tag)
            result += String(feature.value)
        else:
            result += "E"
        result += ";"
    result += "|"
    for feature in parse_css_features(input):
        _bytes(result, feature.tag)
        result += String(feature.value) + ";"
    result += "|"
    for maybe in parse_css_variation_list(input):
        if maybe:
            var variation = maybe.value()
            _bytes(result, variation.tag)
            result += String(bitcast[DType.uint32](variation.value))
        else:
            result += "E"
        result += ";"
    return result^


def main() raises:
    var content = Path(String(argv()[1])).read_text()
    for line in content.split("\n"):
        print(_report(String(line)))
