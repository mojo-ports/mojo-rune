# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/hidden_axes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer: `hidden_axes` of the macOS system fonts at several weights (compare with the Rust
output of the same loop). Run from the repository root."""
from std.memory import bitcast
from rune_font.sfnt import FontRef
from rune_text_fonts.fonts_hidden_axes import hidden_axes
from rune_text_fonts.golden.golden_collection import read_file


def hex8(x: Float32) -> String:
    var u = Int(bitcast[DType.uint32](x))
    var digits = "0123456789abcdef"
    var out = String()
    for i in range(8):
        var nib = (u >> (28 - 4 * i)) & 15
        out += String(digits[byte=nib : nib + 1])
    return out


def main() raises:
    var files: List[String] = [
        "SFNS", "SFNSItalic", "SFNSMono", "SFNSMonoItalic", "SFNSRounded", "SFCompact", "SFCompactItalic",
        "SFCompactRounded", "NewYork", "NewYorkItalic", "SFArabic", "SFHebrew", "SFGeorgian", "SFArmenian",
        "SFCamera", "Apple Symbols", "Geneva", "Keyboard",
    ]
    var weights: List[Float32] = [100.0, 250.0, 400.0, 500.0, 650.0, 700.0, 900.0]
    for f in files:
        var path = "/System/Library/Fonts/" + f + ".ttf"
        var font: FontRef
        try:
            font = FontRef(read_file(path), 0)
        except:
            print(f, "missing")
            continue
        for w in weights:
            var parts = List[String]()
            for v in hidden_axes(font, w):
                var t = v.tag
                var tg = String()
                for k in range(4):
                    tg += chr(Int(t[k]))
                parts.append(tg + ":" + hex8(v.value))
            var wstr = String(Int(w)) if w == Float32(Int(w)) else String(w)
            print(f, wstr, " ".join(parts))
