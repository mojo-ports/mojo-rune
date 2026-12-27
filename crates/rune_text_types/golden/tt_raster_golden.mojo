# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_raster import ApplePipeline, FontSmoothing, GlyphEffect, OutlineHint, SmoothingSupportKind, SubpixelOrder, browser_default


def main():
    var modes = FontSmoothing.all()
    print(FontSmoothing.default() == FontSmoothing.Off, FontSmoothing.classic() == FontSmoothing.Off)
    for i in range(len(modes)):
        var mode = modes[i]
        var lookup = mode.look()
        var coverage = -1
        var hint = -1
        var weight = False
        var whole_pens = False
        if lookup:
            var look = lookup.value()
            coverage = Int(look.coverage.to_tag())
            var hints = [OutlineHint.None_, OutlineHint.CoreGraphics, OutlineHint.Auto, OutlineHint.DirectWrite]
            for j in range(len(hints)):
                if look.hint == hints[j]:
                    hint = j
            weight = look.macos_weight
            whole_pens = look.whole_pens
        var drawn = -1
        for j in range(len(modes)):
            if mode.drawn(False) == modes[j]:
                drawn = j
        var support = mode.support()
        print(i, mode.pipeline().bits(), mode.pipeline_with_user_smoothing(False).bits(),
              mode.pipeline_with_user_smoothing(True).bits(), mode.outline_key().or_else(0),
              coverage, hint, weight, whole_pens, mode.lcd(), drawn, mode.drawn(True) == mode,
              support.kind == SmoothingSupportKind.Yes, support.reason)
    for bits in range(8):
        print(ApplePipeline(Bool(bits & 1), Bool(bits & 2), Bool(bits & 4)).bits())
    for tag in range(256):
        var order = SubpixelOrder.from_tag(UInt8(tag))
        if order:
            print(tag, order.value().to_tag(), order.value().is_bgr(), order.value().allows_lcd())
        else:
            print(tag, "-")
    var platforms: List[String] = ["", "Ma", "mAc", "MAC", "MacIntel", "macOS", "Mác", "Ma🚀", "Win32", "iPhone", " Mac"]
    for platform in platforms:
        for touches in range(4):
            print(browser_default(platform, UInt32(touches)) == FontSmoothing.On)
    var state = UInt32(44)
    for i in range(16384):
        state = state * 1664525 + 1013904223
        var a = bitcast[DType.float32](state)
        state = state * 1664525 + 1013904223
        var b = bitcast[DType.float32](state)
        if i % 2 == 0:
            a = Float32(i // 2) / 16.0 + 0.03125
        var s = GlyphEffect.stroke(a).key_bits()
        var h = GlyphEffect.shadow(a, b).key_bits()
        print(s[0], s[1], h[0], h[1])
