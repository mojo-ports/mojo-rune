# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/fallback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden printer: routes for 10k LCG strings, and trak spacing of the macOS system font."""
from std.memory import bitcast
from rune_text_fonts.fallback import Route, RouteRange, routes
from rune_font.sfnt import FontRef
from rune_text_fonts.trak import Trak


def hex8(x: Float32) -> String:
    var u = Int(bitcast[DType.uint32](x))
    var digits = "0123456789abcdef"
    var s = String()
    for k in range(8):
        var nib = (u >> ((7 - k) * 4)) & 15
        s += String(digits[byte=nib])
    return s


def main() raises:
    var pool = List[Int]()
    for c in "abcXYZ019 .,#*\r\n\t-".codepoints():
        pool.append(Int(c.to_u32()))
    var rest: List[Int] = [
        0xE9, 0x301, 0x600, 0x4E2D, 0x6587, 0x3042, 0xAC00, 0x5D0, 0x627, 0x915, 0xE01, 0x2019, 0x2014, 0x2022, 0x2192, 0x2265, 0x2260,
        0x2318, 0x21E7, 0x2325, 0x2303, 0x23CE, 0x21A9, 0x21B5, 0x232B, 0x2326, 0x238B, 0x21E5, 0x21E4, 0x21EA, 0x21DE, 0x21DF, 0x2324, 0x2327, 0x23CF,
        0x2764, 0x2600, 0x2714, 0x2713, 0xA9, 0x263A, 0x2705, 0x26A1, 0x1F525, 0x1F680, 0x1F468, 0x1F469, 0x1F466, 0x1F4BB, 0x1F3F4, 0x1F308, 0x1F91D,
        0xFE0F, 0xFE0E, 0x200D, 0x20E3, 0x1F3FB, 0x1F3FD, 0x1F3FF, 0x1F1FA, 0x1F1F8, 0x1F1EB, 0x1F1F7, 0xE0067, 0xE0062, 0xE007F,
        0x211D, 0x210E, 0x212C, 0x1D465, 0x1D453, 0x1D7D8, 0x2200, 0x2208, 0x2295, 0x2207, 0x27E8, 0x2308, 0x222B, 0x221A, 0x221E, 0x2202, 0x2A00, 0x2980, 0x2150, 0x1F100, 0x1FB00, 0x2E00,
    ]
    for r in rest:
        pool.append(r)
    var state = UInt64(0x9E3779B97F4A7C15)
    for n in range(10000):
        state = state * 6364136223846793005 + 1442695040888963407
        var ln = 1 + Int(UInt32(state >> 33) % 24)
        var s = String()
        for _ in range(ln):
            state = state * 6364136223846793005 + 1442695040888963407
            s += chr(pool[Int(UInt32(state >> 33)) % len(pool)])
        var line = String(n) + ":"
        for r in routes(s):
            var t = "M"
            if r.route == Route.Emoji:
                t = "E"
            elif r.route == Route.Keyboard:
                t = "K"
            line += " " + String(r.start) + "-" + String(r.end) + t
        print(line)
    with open("/System/Library/Fonts/SFNS.ttf", "r") as f:
        var font = FontRef(f.read_bytes(), 0)
        var tk = Trak.of(font)
        if not tk:
            print("trak none")
            return
        var t = tk.take()
        var pts: List[Float32] = [9.0, 12.0, 13.5, 17.0, 24.25, 40.0]
        for pi in range(400):
            for ci in range(6):
                var px = Float32(4.0) + Float32(pi) * 0.37
                var pt = pts[ci]
                for on in range(2):
                    var o = on == 0
                    var oi = 1 if o else 0
                    print("sp", pi, ci, oi, hex8(t.spacing(px, pt, o)), hex8(t.spacing(pt, px, o)))
