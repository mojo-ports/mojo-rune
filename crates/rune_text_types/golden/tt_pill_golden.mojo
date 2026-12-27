# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_core.color import Color
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_pill import BareIcon, PillChip, Replace
from rune_text_types.tt_span import PillMetrics


def _next(mut state: UInt32) -> Float32:
    state = state * 1664525 + 1013904223
    return bitcast[DType.float32](state)


def _bits(value: Float32) -> UInt32:
    return bitcast[DType.uint32](value)


def main():
    var state = UInt32(44)
    for i in range(4096):
        var a = _next(state)
        var b = _next(state)
        var c = _next(state)
        var d = _next(state)
        var e = _next(state)
        var chip = PillChip[String](UInt32(i), UInt32(i + 2))
        if i & 1 != 0:
            chip.icon = Icon("icon", 16, "<path/>")
        if i & 2 != 0:
            chip.image = String("lead")
        if i & 4 != 0:
            var bare = BareIcon[String](a, b, c, None, None, None, None)
            if i & 8 != 0:
                bare.image = String("bare")
            if i & 16 != 0:
                bare.replace = Replace(a, b, c, d, e)
            if i & 32 != 0:
                bare.label = String("Étiquette")
            if i & 64 != 0:
                bare.help = String("説明")
            chip.bare = bare^
        if i & 128 != 0:
            chip.pad_x = a
        if i & 256 != 0:
            chip.margin_x = b
        if i & 512 != 0:
            chip.icon_anim_rate = AnimRate.ICON_DEFAULT()
        if i & 1024 != 0:
            chip.icon_playback = AnimPlayback.paused()
        if i & 2048 != 0:
            chip.ring = (Color(0, 0.5, 1, 1), c)

        var copied = chip.copy()
        var metrics = copied.metrics(PillMetrics(1.5, 3.0, 12.0, 2.0))
        var size = UInt32(0)
        var width = UInt32(0)
        var rise = UInt32(0)
        var label = Int(0)
        var help = Int(0)
        if copied.bare:
            var bare = copied.bare.value().copy()
            size = _bits(bare.size)
            if bare.replace:
                width = _bits(bare.replace.value().width)
                rise = _bits(bare.replace.value().rise)
            if bare.label:
                label = bare.label.value().byte_length()
            if bare.help:
                help = bare.help.value().byte_length()
        print(copied.start, copied.end, Int(copied.has_image()), Int(copied.has_lead_visual()),
              size, width, rise, label, help, _bits(metrics.margin), _bits(metrics.pad),
              _bits(metrics.lead(copied.has_lead_visual())), _bits(metrics.trail()),
              Int(Bool(copied.icon_anim_rate)), Int(Bool(copied.icon_playback)), Int(Bool(copied.ring)))
