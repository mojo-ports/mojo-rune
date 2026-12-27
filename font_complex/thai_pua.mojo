# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/thai_lao.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Legacy Thai mark positioning through Windows and Mac private-use glyphs."""


trait ThaiPuaCmap:
    def map(self, cp: UInt32) -> UInt16:
        """Return the glyph ID, using zero for missing or .notdef."""
        ...


comptime NOP = 0
comptime SHIFT_DOWN = 1
comptime SHIFT_LEFT = 2
comptime SHIFT_DOWN_LEFT = 3
comptime REMOVE_DESCENDER = 4


def _above_vowel(cp: UInt32) -> Bool:
    return (
        cp == 0x0E31 or 0x0E34 <= cp <= 0x0E37
        or cp == 0x0E47 or 0x0E4D <= cp <= 0x0E4E
    )


def _substitute[Cmap: ThaiPuaCmap](
    cmap: Cmap, cp: UInt32, action: Int
) -> UInt16:
    var win = UInt32(0)
    var mac = UInt32(0)
    if 0x0E48 <= cp <= 0x0E4C:
        var offset = cp - 0x0E48
        if action == SHIFT_DOWN:
            win = 0xF70A + offset
            mac = 0xF88B + 3 * offset
        elif action == SHIFT_LEFT:
            win = 0xF713 + offset
            mac = 0xF88A + 3 * offset
        elif action == SHIFT_DOWN_LEFT:
            win = 0xF705 + offset
            mac = 0xF88C + 3 * offset
    elif action == SHIFT_DOWN and 0x0E38 <= cp <= 0x0E3A:
        win = 0xF718 + (cp - 0x0E38)
        mac = 0xF89B + (cp - 0x0E38)
    elif action == SHIFT_LEFT:
        if 0x0E34 <= cp <= 0x0E37:
            win = 0xF701 + (cp - 0x0E34)
            mac = 0xF885 + (cp - 0x0E34)
        else:
            match cp:
                case 0x0E31:
                    win = 0xF710
                    mac = 0xF884
                case 0x0E47:
                    win = 0xF712
                    mac = 0xF889
                case 0x0E4D:
                    win = 0xF711
                    mac = 0xF899
                case _:
                    return 0
    elif action == REMOVE_DESCENDER:
        match cp:
            case 0x0E0D:
                win = 0xF70F
                mac = 0xF89A
            case 0x0E10:
                win = 0xF700
                mac = 0xF89E
            case _:
                return 0
    if win == 0:
        return 0
    var gid = cmap.map(win)
    return gid if gid != 0 else cmap.map(mac)


def apply_thai_pua_fallback[Cmap: ThaiPuaCmap](
    cmap: Cmap, chars: Span[UInt32, _], glyphs: Span[UInt16, MutAnyOrigin]
):
    """Substitute mapped legacy glyph IDs in the common prefix of chars and glyphs."""
    # Above states 0, 1, 2, 3 permit lowering, left adjustment, a second
    # left adjustment, or no adjustment. Below states 0, 1, 2 permit a mark
    # without adjustment, descender removal, or lowering the mark.
    var above = 3
    var below = 2
    var base = 0
    for index in range(min(len(chars), len(glyphs))):
        var cp = chars[index]
        var action = NOP
        if 0x0E38 <= cp <= 0x0E3A:
            if below == 1:
                action = REMOVE_DESCENDER
            elif below == 2:
                action = SHIFT_DOWN
            below = 2
        elif _above_vowel(cp):
            if above == 1:
                action = SHIFT_LEFT
                above = 2
            else:
                above = 3
        elif 0x0E48 <= cp <= 0x0E4C:
            if above == 1:
                action = SHIFT_DOWN_LEFT
                above = 2
            else:
                if above == 0:
                    action = SHIFT_DOWN
                elif above == 2:
                    action = SHIFT_LEFT
                above = 3
        else:
            base = index
            above = 0
            below = 0
            if cp == 0x0E1B or cp == 0x0E1D or cp == 0x0E1F:
                above = 1
            elif cp == 0x0E0D or cp == 0x0E10:
                below = 1
            elif cp == 0x0E0E or cp == 0x0E0F:
                below = 2
            elif not (0x0E01 <= cp <= 0x0E2E):
                above = 3
                below = 2
            continue

        if action != NOP:
            var target = base if action == REMOVE_DESCENDER else index
            var gid = _substitute(cmap, chars[target], action)
            if gid != 0:
                glyphs[target] = gid
