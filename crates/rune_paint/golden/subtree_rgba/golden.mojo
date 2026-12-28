# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/rgba.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for subtree_rgba: same RNG and pixel stream as the Rust rgba harness.

Run from crates/:
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/subtree_rgba/golden.mojo
"""
from rune_paint.subtree_rgba import premul_to_straight_rgba, straight_alpha


def hex2(b: UInt8) -> String:
    var digits = "0123456789abcdef"
    var v = Int(b)
    return String(digits[byte=v // 16]) + String(digits[byte=v % 16])


def main() raises:
    var s: UInt64 = 0x13579BDF2468ACE0
    for ci in range(400):
        # xorshift64 step used by every draw below
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        var n = Int(1 + (s % 70))
        var px = List[UInt8]()
        for k in range(n * 4):
            s ^= s << 13
            s ^= s >> 7
            s ^= s << 17
            var v = s
            if k % 4 == 3:
                var sel = v % 5
                if sel == 0:
                    px.append(0)
                elif sel == 1:
                    px.append(255)
                else:
                    px.append(UInt8((v >> 8) & 0xFF))
            else:
                px.append(UInt8((v >> 8) & 0xFF))
        var mode = ci % 4
        var bgra = (mode & 1) == 1
        var srgb = (mode & 2) == 2
        if ci % 5 == 4:
            straight_alpha(px)
        else:
            premul_to_straight_rgba(px, bgra, srgb)
        var line = String(ci) + " "
        for b in px:
            line += hex2(b)
        print(line)
