# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Area downsample sweep; prints `area CASE WxH->NWxNH HASH` (FNV-1a of RGBA8 output).

Must match `step71_area` (Rust) line for line. Inputs come from the same LCG as the Rust driver.
"""

from rune_image.mips.area.mod import downsample_rgba


@fieldwise_init
struct Lcg(Copyable):
    var s: UInt64

    def next(mut self) -> UInt64:
        self.s = self.s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.s >> UInt64(33)


def fnv1a(px: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for i in range(len(px)):
        h = h ^ UInt64(px[i])
        h = h * UInt64(0x100000001B3)
    return h


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var s = String()
    var shift = 60
    while shift >= 0:
        var nib = Int((v >> UInt64(shift)) & UInt64(15))
        s += String(digits[byte=nib : nib + 1])
        shift -= 4
    return s


def main() raises:
    var g = Lcg(UInt64(71))
    for ci in range(400):
        var w = Int(g.next() % UInt64(70)) + 1
        var h = Int(g.next() % UInt64(70)) + 1
        var mode = Int(g.next() % UInt64(3))
        var nw: Int
        var nh: Int
        if mode == 0:
            # dyadic: pick a power-of-two divisor of the source size
            var k = Int(g.next() % UInt64(3))
            nw = max(1, w >> k)
            nh = max(1, h >> k)
            w = nw << k
            h = nh << k
        else:
            nw = Int(g.next() % UInt64(w)) + 1
            nh = Int(g.next() % UInt64(h)) + 1
        var alpha_opaque = (g.next() % UInt64(2)) == UInt64(0)
        var px = List[UInt8](capacity=w * h * 4)
        for _ in range(w * h):
            for _ in range(3):
                px.append(UInt8(g.next() % UInt64(256)))
            if alpha_opaque:
                px.append(UInt8(255))
            else:
                px.append(UInt8(g.next() % UInt64(256)))
        var out = downsample_rgba(w, h, px, nw, nh)
        print("area", ci, String(w) + "x" + String(h) + "->" + String(nw) + "x" + String(nh), hex16(fnv1a(out)))
