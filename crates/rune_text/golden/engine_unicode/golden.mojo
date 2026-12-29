# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/unicode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the golden diff for engine/unicode: prints the same lines as the Rust driver
in this directory (src/main.rs). Run through run.sh, which diffs the two outputs."""
from rune_text.engine.unicode import (
    EmojiDFA,
    EmojiSegmentationCategory,
    UnicodeData,
    Whitespace,
    contributes_to_shaping,
    is_cjk_common_char,
    is_cjk_script,
    is_neutral_script,
    is_zero_width_format_control,
    script_to_iso15924,
    script_to_opentype,
    should_force_normalize,
)
from rune_unicode.bidi_data import BidiPairedBracketType


def _b(v: Bool) -> String:
    return "1" if v else "0"


def _hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for i in range(8):
        var shift = UInt32(28 - 4 * i)
        out += String(digits[byte=Int((v >> shift) & 15)])
    return out^


def _hexU(v: UInt32) -> String:
    var digits = "0123456789ABCDEF"
    if v == 0:
        return "0"
    var x = v
    var rev = List[String]()
    while x > 0:
        rev.append(String(digits[byte=Int(x & 15)]))
        x >>= 4
    var out = String()
    for i in range(len(rev) - 1, -1, -1):
        out += rev[i]
    return out^


def _pbt(t: BidiPairedBracketType) -> UInt8:
    if t == BidiPairedBracketType.Open:
        return 1
    if t == BidiPairedBracketType.Close:
        return 2
    return 0


def _emit_cp(ud: UnicodeData, cp: UInt32) -> String:
    var ch = cp
    var script = ud.script(ch)
    var iso = script_to_iso15924(script)
    var ot = script_to_opentype(iso)
    var gc = ud.general_category(ch)
    var gcb = ud.grapheme_cluster_break(ch)
    var vs = ud.is_variation_selector(ch)
    var br = ud.bracket(ch)
    var ws = Whitespace.from_char(ch)
    var ib = iso.to_bytes()
    var iso_s = String()
    for k in range(4):
        iso_s += chr(Int(ib[k]))
    var mg = String("-1")
    if br.mirroring_glyph:
        mg = String(br.mirroring_glyph.value())
    var fields = List[String]()
    fields.append(String(cp))
    fields.append(iso_s)
    fields.append(_hex8(ot.to_u32()))
    fields.append(_b(is_neutral_script(script)))
    fields.append(_b(is_cjk_script(script)))
    fields.append(_b(is_cjk_common_char(ch, script)))
    fields.append(String(Int(gc.to_u8())))
    fields.append(String(Int(ud.bidi_class(ch).to_u8())))
    fields.append(String(Int(gcb.to_u8())))
    fields.append(_b(ud.is_emoji(ch)))
    fields.append(_b(ud.is_emoji_presentation(ch)))
    fields.append(_b(ud.is_emoji_modifier(ch)))
    fields.append(_b(ud.is_emoji_modifier_base(ch)))
    fields.append(_b(ud.is_emoji_or_pictograph(ch)))
    fields.append(_b(vs))
    fields.append(_b(ud.is_region_indicator(ch)))
    fields.append(String(Int(ud.emoji_category(ch).to_u8())))
    fields.append(_b(contributes_to_shaping(gc, script, gcb)))
    fields.append(_b(should_force_normalize(ch, gcb, vs)))
    fields.append(_b(is_zero_width_format_control(ch)))
    fields.append(mg)
    fields.append(_b(br.mirrored))
    fields.append(String(Int(_pbt(br.paired_bracket_type))))
    fields.append(String(Int(ws.to_bits())))
    fields.append(_b(ws.is_space_or_nbsp()))
    fields.append(_b(ws.is_whitespace()))
    var line = String()
    for i in range(len(fields)):
        if i > 0:
            line += " "
        line += fields[i]
    return line^


def _emit_seq(ud: UnicodeData, seq: List[UInt32]) -> String:
    var dfa = EmojiDFA()
    var hx = String()
    for k in range(len(seq)):
        if k > 0:
            hx += "_"
        hx += _hexU(seq[k])
        dfa.step(ud.emoji_category(seq[k]))
    return (
        "SEQ " + hx + " " + String(Int(dfa.presentation_style(False).to_u8()))
        + " " + String(Int(dfa.presentation_style(True).to_u8())) + "\n"
    )


def main() raises:
    var ud = UnicodeData.new()
    var out = String()
    # 0..=0x1FFFF, then 0xE0000..=0xE01EF; surrogates skipped (not Rust `char`).
    for cp in range(0, 0x20000):
        if cp >= 0xD800 and cp <= 0xDFFF:
            continue
        out += _emit_cp(ud, UInt32(cp)) + "\n"
    for cp in range(0xE0000, 0xE01F0):
        out += _emit_cp(ud, UInt32(cp)) + "\n"
    for b in range(256):
        var w = Whitespace.from_bits(UInt8(b))
        out += (
            "WSBITS " + String(b) + " " + String(Int(w.to_bits())) + " "
            + _b(w.is_space_or_nbsp()) + " " + _b(w.is_whitespace()) + "\n"
        )
    var reps = List[UInt32]()
    var rep_values = [
        0x30, 0x23, 0x20E3, 0x200D, 0xFE0E, 0xFE0F, 0x1F3F4, 0xE0030, 0xE0061, 0xE007F,
        0x1F1E6, 0x1F1FA, 0x1F44D, 0x1F3FB, 0x2764, 0x41, 0x1F600, 0x1F468, 0x2640, 0x1F3C3,
    ]
    for i in range(len(rep_values)):
        reps.append(UInt32(rep_values[i]))
    var n = len(reps)
    # Sequence lengths 1..3 in the same order as the Rust driver.
    for a in range(n):
        var one = List[UInt32]()
        one.append(reps[a])
        out += _emit_seq(ud, one)
        for b in range(n):
            var two = List[UInt32]()
            two.append(reps[a])
            two.append(reps[b])
            out += _emit_seq(ud, two)
            for c in range(n):
                var three = List[UInt32]()
                three.append(reps[a])
                three.append(reps[b])
                three.append(reps[c])
                out += _emit_seq(ud, three)
    print(out, end="")
