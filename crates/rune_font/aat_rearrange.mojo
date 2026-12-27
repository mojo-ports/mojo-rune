# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT morx rearrangement verbs applied to a glyph-id span."""

def aat_rearrange_glyph_ids(glyphs: Span[UInt16, MutAnyOrigin], start: Int, end: Int, verb: UInt8):
    if start < 0 or end < start or end > len(glyphs) or verb > 15:
        return
    var left_count = 0
    var right_count = 0
    var reverse_left = False
    var reverse_right = False
    match verb:
        case 1: left_count = 1
        case 2: right_count = 1
        case 3: left_count = 1; right_count = 1
        case 4: left_count = 2
        case 5: left_count = 2; reverse_left = True
        case 6: right_count = 2
        case 7: right_count = 2; reverse_right = True
        case 8: left_count = 1; right_count = 2
        case 9: left_count = 1; right_count = 2; reverse_right = True
        case 10: left_count = 2; right_count = 1
        case 11: left_count = 2; right_count = 1; reverse_left = True
        case 12: left_count = 2; right_count = 2
        case 13: left_count = 2; right_count = 2; reverse_left = True
        case 14: left_count = 2; right_count = 2; reverse_right = True
        case 15: left_count = 2; right_count = 2; reverse_left = True; reverse_right = True
        case _: return
    var count = end - start
    if count < left_count + right_count or count > 64 or (left_count == 0 and right_count == 0):
        return
    var l0: UInt16 = 0
    var l1: UInt16 = 0
    var r0: UInt16 = 0
    var r1: UInt16 = 0
    if left_count > 0:
        l0 = glyphs[start]
    if left_count > 1:
        l1 = glyphs[start + 1]
    if right_count > 0:
        r0 = glyphs[end - right_count]
    if right_count > 1:
        r1 = glyphs[end - 1]
    if reverse_left and left_count == 2:
        var temp = l0
        l0 = l1
        l1 = temp
    if reverse_right and right_count == 2:
        var temp = r0
        r0 = r1
        r1 = temp
    var middle = count - left_count - right_count
    if right_count > left_count:
        var index = middle
        while index > 0:
            index -= 1
            glyphs[start + right_count + index] = glyphs[start + left_count + index]
    else:
        for index in range(middle):
            glyphs[start + right_count + index] = glyphs[start + left_count + index]
    if right_count > 0:
        glyphs[start] = r0
    if right_count > 1:
        glyphs[start + 1] = r1
    if left_count > 0:
        glyphs[end - left_count] = l0
    if left_count > 1:
        glyphs[end - 1] = l1
