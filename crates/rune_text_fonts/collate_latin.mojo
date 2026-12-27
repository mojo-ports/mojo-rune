# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collate/latin.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Latin alphabet primary weights, language tailorings, accent secondary ranks and common NFD
base+mark compositions for `collate_fallback`. Characters are Unicode scalar values (`UInt32`)."""

comptime LANG_ROOT = 0
comptime LANG_TURKISH = 1
comptime LANG_SWEDISH = 2
comptime LANG_DANO_NORW = 3
comptime LANG_SPANISH = 4
comptime LANG_POLISH = 5
comptime LANG_CZECH = 6
comptime LANG_SOUTH_SLAVIC = 7
comptime LANG_LITHUANIAN = 8
comptime LANG_LATVIAN = 9
comptime LANG_ESTONIAN = 10
comptime LANG_HUNGARIAN = 11
comptime LANG_ICELANDIC = 12

comptime SEC_ACUTE = 1
comptime SEC_GRAVE = 2
comptime SEC_BREVE = 3
comptime SEC_CIRCUMFLEX = 4
comptime SEC_CARON = 5
comptime SEC_RING = 6
comptime SEC_DIAERESIS = 7
comptime SEC_DOUBLE_ACUTE = 8
comptime SEC_TILDE = 9
comptime SEC_DOT_ABOVE = 10
comptime SEC_CEDILLA = 11
comptime SEC_OGONEK = 12
comptime SEC_MACRON = 13
comptime SEC_COMMA_BELOW = 14
comptime SEC_DOT_BELOW = 15
comptime SEC_HOOK_ABOVE = 16
comptime SEC_HORN = 17
comptime SEC_STROKE = 18
comptime SEC_DOTLESS = 19
comptime SEC_LIGATURE = 20
comptime SEC_VARIANT = 21

comptime LM_NONE = 0
comptime LM_SINGLE = 1
comptime LM_PAIR = 2


def _prim(tag: String) -> String:
    var out = String()
    for b in tag.as_bytes():
        if b == 45 or b == 95:
            break
        out += chr(Int(b) + 32) if (b >= 65 and b <= 90) else chr(Int(b))
    return out^


def lang_from_tag(tag: Optional[String]) -> Int:
    if not tag:
        return LANG_ROOT
    var p = _prim(tag.value())
    if p == "tr" or p == "az":
        return LANG_TURKISH
    if p == "sv" or p == "fi":
        return LANG_SWEDISH
    if p == "da" or p == "nb" or p == "nn" or p == "no":
        return LANG_DANO_NORW
    if p == "es":
        return LANG_SPANISH
    if p == "pl":
        return LANG_POLISH
    if p == "cs" or p == "sk":
        return LANG_CZECH
    if p == "hr" or p == "sl" or p == "bs" or p == "sr":
        return LANG_SOUTH_SLAVIC
    if p == "lt":
        return LANG_LITHUANIAN
    if p == "lv":
        return LANG_LATVIAN
    if p == "et":
        return LANG_ESTONIAN
    if p == "hu":
        return LANG_HUNGARIAN
    if p == "is":
        return LANG_ICELANDIC
    return LANG_ROOT


def mark_rank(c: UInt32) -> Int:
    if c == 0x301:
        return SEC_ACUTE
    if c == 0x300:
        return SEC_GRAVE
    if c == 0x306:
        return SEC_BREVE
    if c == 0x302:
        return SEC_CIRCUMFLEX
    if c == 0x30c:
        return SEC_CARON
    if c == 0x30a:
        return SEC_RING
    if c == 0x308:
        return SEC_DIAERESIS
    if c == 0x30b:
        return SEC_DOUBLE_ACUTE
    if c == 0x303:
        return SEC_TILDE
    if c == 0x307:
        return SEC_DOT_ABOVE
    if c == 0x327:
        return SEC_CEDILLA
    if c == 0x328:
        return SEC_OGONEK
    if c == 0x304:
        return SEC_MACRON
    if c == 0x326:
        return SEC_COMMA_BELOW
    if c == 0x323:
        return SEC_DOT_BELOW
    if c == 0x309:
        return SEC_HOOK_ABOVE
    if c == 0x31b:
        return SEC_HORN
    if c == 0x335 or c == 0x337 or c == 0x338:
        return SEC_STROKE
    if c >= 0x300 and c <= 0x36F:
        return 32 + Int(c - 0x300)
    return 0


def compose_latin(base_ch: UInt32, mark: UInt32) -> Optional[UInt32]:
    if base_ch == 0x49 and mark == 0x307:
        return Optional[UInt32](0x130)
    var lower = base_ch + 32 if (base_ch >= 0x41 and base_ch <= 0x5A) else base_ch
    if lower == 0x61 and mark == 0x300:
        return Optional[UInt32](0xe0)
    if lower == 0x61 and mark == 0x301:
        return Optional[UInt32](0xe1)
    if lower == 0x61 and mark == 0x302:
        return Optional[UInt32](0xe2)
    if lower == 0x61 and mark == 0x303:
        return Optional[UInt32](0xe3)
    if lower == 0x61 and mark == 0x308:
        return Optional[UInt32](0xe4)
    if lower == 0x61 and mark == 0x30a:
        return Optional[UInt32](0xe5)
    if lower == 0x61 and mark == 0x328:
        return Optional[UInt32](0x105)
    if lower == 0x63 and mark == 0x301:
        return Optional[UInt32](0x107)
    if lower == 0x63 and mark == 0x30c:
        return Optional[UInt32](0x10d)
    if lower == 0x63 and mark == 0x327:
        return Optional[UInt32](0xe7)
    if lower == 0x64 and mark == 0x30c:
        return Optional[UInt32](0x10f)
    if lower == 0x65 and mark == 0x300:
        return Optional[UInt32](0xe8)
    if lower == 0x65 and mark == 0x301:
        return Optional[UInt32](0xe9)
    if lower == 0x65 and mark == 0x302:
        return Optional[UInt32](0xea)
    if lower == 0x65 and mark == 0x308:
        return Optional[UInt32](0xeb)
    if lower == 0x65 and mark == 0x30c:
        return Optional[UInt32](0x11b)
    if lower == 0x65 and mark == 0x328:
        return Optional[UInt32](0x119)
    if lower == 0x67 and mark == 0x306:
        return Optional[UInt32](0x11f)
    if lower == 0x67 and mark == 0x327:
        return Optional[UInt32](0x123)
    if lower == 0x69 and mark == 0x300:
        return Optional[UInt32](0xec)
    if lower == 0x69 and mark == 0x301:
        return Optional[UInt32](0xed)
    if lower == 0x69 and mark == 0x302:
        return Optional[UInt32](0xee)
    if lower == 0x69 and mark == 0x308:
        return Optional[UInt32](0xef)
    if lower == 0x6b and mark == 0x327:
        return Optional[UInt32](0x137)
    if lower == 0x6c and mark == 0x327:
        return Optional[UInt32](0x13c)
    if lower == 0x6e and mark == 0x301:
        return Optional[UInt32](0x144)
    if lower == 0x6e and mark == 0x303:
        return Optional[UInt32](0xf1)
    if lower == 0x6e and mark == 0x30c:
        return Optional[UInt32](0x148)
    if lower == 0x6e and mark == 0x327:
        return Optional[UInt32](0x146)
    if lower == 0x6f and mark == 0x300:
        return Optional[UInt32](0xf2)
    if lower == 0x6f and mark == 0x301:
        return Optional[UInt32](0xf3)
    if lower == 0x6f and mark == 0x302:
        return Optional[UInt32](0xf4)
    if lower == 0x6f and mark == 0x303:
        return Optional[UInt32](0xf5)
    if lower == 0x6f and mark == 0x308:
        return Optional[UInt32](0xf6)
    if lower == 0x6f and mark == 0x30b:
        return Optional[UInt32](0x151)
    if lower == 0x72 and mark == 0x30c:
        return Optional[UInt32](0x159)
    if lower == 0x73 and mark == 0x301:
        return Optional[UInt32](0x15b)
    if lower == 0x73 and mark == 0x30c:
        return Optional[UInt32](0x161)
    if lower == 0x73 and mark == 0x326:
        return Optional[UInt32](0x219)
    if lower == 0x73 and mark == 0x327:
        return Optional[UInt32](0x15f)
    if lower == 0x74 and mark == 0x30c:
        return Optional[UInt32](0x165)
    if lower == 0x74 and mark == 0x326:
        return Optional[UInt32](0x21b)
    if lower == 0x75 and mark == 0x300:
        return Optional[UInt32](0xf9)
    if lower == 0x75 and mark == 0x301:
        return Optional[UInt32](0xfa)
    if lower == 0x75 and mark == 0x302:
        return Optional[UInt32](0xfb)
    if lower == 0x75 and mark == 0x308:
        return Optional[UInt32](0xfc)
    if lower == 0x75 and mark == 0x30a:
        return Optional[UInt32](0x16f)
    if lower == 0x75 and mark == 0x30b:
        return Optional[UInt32](0x171)
    if lower == 0x79 and mark == 0x301:
        return Optional[UInt32](0xfd)
    if lower == 0x79 and mark == 0x308:
        return Optional[UInt32](0xff)
    if lower == 0x7a and mark == 0x301:
        return Optional[UInt32](0x17a)
    if lower == 0x7a and mark == 0x307:
        return Optional[UInt32](0x17c)
    if lower == 0x7a and mark == 0x30c:
        return Optional[UInt32](0x17e)
    return None


@fieldwise_init
struct LatinMap(Copyable, ImplicitlyCopyable):
    """`kind`: `LM_NONE`, `LM_SINGLE(p1, sec)` or `LM_PAIR(p1, p2, sec)`."""

    var kind: Int
    var p1: Int
    var p2: Int
    var sec: Int


def _base(letter: Int) -> Int:
    """`base(b'a' + letter - 1)`: `letter` is 1 for `a`."""
    return letter * 16


def _single(letter: Int, sec: Int) -> LatinMap:
    return LatinMap(LM_SINGLE, _base(letter), 0, sec)


def _tailored(lang: Int, c: UInt32) -> Optional[LatinMap]:
    if lang == LANG_TURKISH:
        if c == 0xc7 or c == 0xe7:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x11e or c == 0x11f:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(7) + 4, 0, 0))
        if c == 0x49 or c == 0x131:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(9) - 4, 0, 0))
        if c == 0x130 or c == 0x69:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(9), 0, 0))
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(15) + 4, 0, 0))
        if c == 0x15e or c == 0x15f:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0xdc or c == 0xfc:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(21) + 4, 0, 0))
    if lang == LANG_SWEDISH:
        if c == 0xc5 or c == 0xe5:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 16, 0, 0))
        if c == 0xc4 or c == 0xe4:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 32, 0, 0))
        if c == 0xc6 or c == 0xe6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 32, 0, SEC_LIGATURE))
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 48, 0, 0))
        if c == 0xd8 or c == 0xf8:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 48, 0, SEC_STROKE))
        if c == 0xdc or c == 0xfc:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(25), 0, SEC_DIAERESIS))
    if lang == LANG_DANO_NORW:
        if c == 0xc6 or c == 0xe6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 16, 0, 0))
        if c == 0xc4 or c == 0xe4:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 16, 0, SEC_DIAERESIS))
        if c == 0xd8 or c == 0xf8:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 32, 0, 0))
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 32, 0, SEC_DIAERESIS))
        if c == 0xc5 or c == 0xe5:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 48, 0, 0))
    if lang == LANG_SPANISH:
        if c == 0xd1 or c == 0xf1:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(14) + 4, 0, 0))
    if lang == LANG_POLISH:
        if c == 0x104 or c == 0x105:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(1) + 4, 0, 0))
        if c == 0x106 or c == 0x107:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x118 or c == 0x119:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(5) + 4, 0, 0))
        if c == 0x141 or c == 0x142:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(12) + 4, 0, 0))
        if c == 0x143 or c == 0x144:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(14) + 4, 0, 0))
        if c == 0xd3 or c == 0xf3:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(15) + 4, 0, 0))
        if c == 0x15a or c == 0x15b:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x179 or c == 0x17a:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 4, 0, 0))
        if c == 0x17b or c == 0x17c:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 8, 0, 0))
    if lang == LANG_CZECH:
        if c == 0x10c or c == 0x10d:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x158 or c == 0x159:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(18) + 4, 0, 0))
        if c == 0x160 or c == 0x161:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x17d or c == 0x17e:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 4, 0, 0))
    if lang == LANG_SOUTH_SLAVIC:
        if c == 0x10c or c == 0x10d:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x106 or c == 0x107:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 8, 0, 0))
        if c == 0x110 or c == 0x111:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(4) + 4, 0, 0))
        if c == 0x160 or c == 0x161:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x17d or c == 0x17e:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 4, 0, 0))
    if lang == LANG_LITHUANIAN:
        if c == 0x10c or c == 0x10d:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x160 or c == 0x161:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x17d or c == 0x17e:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 4, 0, 0))
    if lang == LANG_LATVIAN:
        if c == 0x10c or c == 0x10d:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(3) + 4, 0, 0))
        if c == 0x122 or c == 0x123:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(7) + 4, 0, 0))
        if c == 0x136 or c == 0x137:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(11) + 4, 0, 0))
        if c == 0x13b or c == 0x13c:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(12) + 4, 0, 0))
        if c == 0x145 or c == 0x146:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(14) + 4, 0, 0))
        if c == 0x160 or c == 0x161:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x17d or c == 0x17e:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 4, 0, 0))
    if lang == LANG_ESTONIAN:
        if c == 0x160 or c == 0x161:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 2, 0, 0))
        if c == 0x5a or c == 0x7a:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 4, 0, 0))
        if c == 0x17d or c == 0x17e:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(19) + 6, 0, 0))
        if c == 0xd5 or c == 0xf5:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(23) + 2, 0, 0))
        if c == 0xc4 or c == 0xe4:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(23) + 4, 0, 0))
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(23) + 6, 0, 0))
        if c == 0xdc or c == 0xfc:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(23) + 8, 0, 0))
    if lang == LANG_HUNGARIAN:
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(15) + 4, 0, 0))
        if c == 0x150 or c == 0x151:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(15) + 4, 0, SEC_DOUBLE_ACUTE))
        if c == 0xdc or c == 0xfc:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(21) + 4, 0, 0))
        if c == 0x170 or c == 0x171:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(21) + 4, 0, SEC_DOUBLE_ACUTE))
    if lang == LANG_ICELANDIC:
        if c == 0xd0 or c == 0xf0:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(4) + 4, 0, 0))
        if c == 0xde or c == 0xfe:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 16, 0, 0))
        if c == 0xc6 or c == 0xe6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 32, 0, 0))
        if c == 0xd6 or c == 0xf6:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 48, 0, 0))
        if c == 0xd8 or c == 0xf8:
            return Optional[LatinMap](LatinMap(LM_SINGLE, _base(26) + 48, 0, SEC_STROKE))
    return None


def map_latin(c: UInt32, lang: Int) -> LatinMap:
    var t = _tailored(lang, c)
    if t:
        return t.value()
    if (c >= 0x41 and c <= 0x5A) or (c >= 0x61 and c <= 0x7A):
        var lower = c + 32 if c <= 0x5A else c
        return _single(Int(lower) - 96, 0)
    if c == 0xc0 or c == 0xe0:
        return _single(1, SEC_GRAVE)
    if c == 0xc1 or c == 0xe1:
        return _single(1, SEC_ACUTE)
    if c == 0xc2 or c == 0xe2:
        return _single(1, SEC_CIRCUMFLEX)
    if c == 0xc3 or c == 0xe3:
        return _single(1, SEC_TILDE)
    if c == 0xc4 or c == 0xe4:
        return _single(1, SEC_DIAERESIS)
    if c == 0xc5 or c == 0xe5:
        return _single(1, SEC_RING)
    if c == 0xc6 or c == 0xe6:
        return LatinMap(LM_PAIR, _base(1), _base(5), SEC_LIGATURE)
    if c == 0xc7 or c == 0xe7:
        return _single(3, SEC_CEDILLA)
    if c == 0xc8 or c == 0xe8:
        return _single(5, SEC_GRAVE)
    if c == 0xc9 or c == 0xe9:
        return _single(5, SEC_ACUTE)
    if c == 0xca or c == 0xea:
        return _single(5, SEC_CIRCUMFLEX)
    if c == 0xcb or c == 0xeb:
        return _single(5, SEC_DIAERESIS)
    if c == 0xcc or c == 0xec:
        return _single(9, SEC_GRAVE)
    if c == 0xcd or c == 0xed:
        return _single(9, SEC_ACUTE)
    if c == 0xce or c == 0xee:
        return _single(9, SEC_CIRCUMFLEX)
    if c == 0xcf or c == 0xef:
        return _single(9, SEC_DIAERESIS)
    if c == 0xd0 or c == 0xf0:
        return _single(4, SEC_STROKE)
    if c == 0xd1 or c == 0xf1:
        return _single(14, SEC_TILDE)
    if c == 0xd2 or c == 0xf2:
        return _single(15, SEC_GRAVE)
    if c == 0xd3 or c == 0xf3:
        return _single(15, SEC_ACUTE)
    if c == 0xd4 or c == 0xf4:
        return _single(15, SEC_CIRCUMFLEX)
    if c == 0xd5 or c == 0xf5:
        return _single(15, SEC_TILDE)
    if c == 0xd6 or c == 0xf6:
        return _single(15, SEC_DIAERESIS)
    if c == 0xd8 or c == 0xf8:
        return _single(15, SEC_STROKE)
    if c == 0xd9 or c == 0xf9:
        return _single(21, SEC_GRAVE)
    if c == 0xda or c == 0xfa:
        return _single(21, SEC_ACUTE)
    if c == 0xdb or c == 0xfb:
        return _single(21, SEC_CIRCUMFLEX)
    if c == 0xdc or c == 0xfc:
        return _single(21, SEC_DIAERESIS)
    if c == 0xdd or c == 0xfd:
        return _single(25, SEC_ACUTE)
    if c == 0xde or c == 0xfe:
        return LatinMap(LM_PAIR, _base(20), _base(8), SEC_LIGATURE)
    if c == 0xdf or c == 0x1e9e:
        return LatinMap(LM_PAIR, _base(19), _base(19), SEC_LIGATURE)
    if c == 0xff or c == 0x178:
        return _single(25, SEC_DIAERESIS)
    if c == 0x100 or c == 0x101:
        return _single(1, SEC_MACRON)
    if c == 0x102 or c == 0x103:
        return _single(1, SEC_BREVE)
    if c == 0x104 or c == 0x105:
        return _single(1, SEC_OGONEK)
    if c == 0x106 or c == 0x107:
        return _single(3, SEC_ACUTE)
    if c == 0x108 or c == 0x109:
        return _single(3, SEC_CIRCUMFLEX)
    if c == 0x10a or c == 0x10b:
        return _single(3, SEC_DOT_ABOVE)
    if c == 0x10c or c == 0x10d:
        return _single(3, SEC_CARON)
    if c == 0x10e or c == 0x10f:
        return _single(4, SEC_CARON)
    if c == 0x110 or c == 0x111:
        return _single(4, SEC_STROKE)
    if c == 0x112 or c == 0x113:
        return _single(5, SEC_MACRON)
    if c == 0x114 or c == 0x115:
        return _single(5, SEC_BREVE)
    if c == 0x116 or c == 0x117:
        return _single(5, SEC_DOT_ABOVE)
    if c == 0x118 or c == 0x119:
        return _single(5, SEC_OGONEK)
    if c == 0x11a or c == 0x11b:
        return _single(5, SEC_CARON)
    if c == 0x11c or c == 0x11d:
        return _single(7, SEC_CIRCUMFLEX)
    if c == 0x11e or c == 0x11f:
        return _single(7, SEC_BREVE)
    if c == 0x120 or c == 0x121:
        return _single(7, SEC_DOT_ABOVE)
    if c == 0x122 or c == 0x123:
        return _single(7, SEC_CEDILLA)
    if c == 0x124 or c == 0x125:
        return _single(8, SEC_CIRCUMFLEX)
    if c == 0x126 or c == 0x127:
        return _single(8, SEC_STROKE)
    if c == 0x128 or c == 0x129:
        return _single(9, SEC_TILDE)
    if c == 0x12a or c == 0x12b:
        return _single(9, SEC_MACRON)
    if c == 0x12c or c == 0x12d:
        return _single(9, SEC_BREVE)
    if c == 0x12e or c == 0x12f:
        return _single(9, SEC_OGONEK)
    if c == 0x130:
        return _single(9, SEC_DOT_ABOVE)
    if c == 0x131:
        return _single(9, SEC_DOTLESS)
    if c == 0x132 or c == 0x133:
        return LatinMap(LM_PAIR, _base(9), _base(10), SEC_LIGATURE)
    if c == 0x134 or c == 0x135:
        return _single(10, SEC_CIRCUMFLEX)
    if c == 0x136 or c == 0x137:
        return _single(11, SEC_CEDILLA)
    if c == 0x138:
        return _single(11, SEC_VARIANT)
    if c == 0x139 or c == 0x13a:
        return _single(12, SEC_ACUTE)
    if c == 0x13b or c == 0x13c:
        return _single(12, SEC_CEDILLA)
    if c == 0x13d or c == 0x13e:
        return _single(12, SEC_CARON)
    if c == 0x13f or c == 0x140:
        return _single(12, SEC_DOT_ABOVE)
    if c == 0x141 or c == 0x142:
        return _single(12, SEC_STROKE)
    if c == 0x143 or c == 0x144:
        return _single(14, SEC_ACUTE)
    if c == 0x145 or c == 0x146:
        return _single(14, SEC_CEDILLA)
    if c == 0x147 or c == 0x148:
        return _single(14, SEC_CARON)
    if c == 0x149:
        return _single(14, SEC_VARIANT)
    if c == 0x14a or c == 0x14b:
        return _single(14, SEC_VARIANT + 1)
    if c == 0x14c or c == 0x14d:
        return _single(15, SEC_MACRON)
    if c == 0x14e or c == 0x14f:
        return _single(15, SEC_BREVE)
    if c == 0x150 or c == 0x151:
        return _single(15, SEC_DOUBLE_ACUTE)
    if c == 0x152 or c == 0x153:
        return LatinMap(LM_PAIR, _base(15), _base(5), SEC_LIGATURE)
    if c == 0x154 or c == 0x155:
        return _single(18, SEC_ACUTE)
    if c == 0x156 or c == 0x157:
        return _single(18, SEC_CEDILLA)
    if c == 0x158 or c == 0x159:
        return _single(18, SEC_CARON)
    if c == 0x15a or c == 0x15b:
        return _single(19, SEC_ACUTE)
    if c == 0x15c or c == 0x15d:
        return _single(19, SEC_CIRCUMFLEX)
    if c == 0x15e or c == 0x15f:
        return _single(19, SEC_CEDILLA)
    if c == 0x160 or c == 0x161:
        return _single(19, SEC_CARON)
    if c == 0x162 or c == 0x163:
        return _single(20, SEC_CEDILLA)
    if c == 0x164 or c == 0x165:
        return _single(20, SEC_CARON)
    if c == 0x166 or c == 0x167:
        return _single(20, SEC_STROKE)
    if c == 0x168 or c == 0x169:
        return _single(21, SEC_TILDE)
    if c == 0x16a or c == 0x16b:
        return _single(21, SEC_MACRON)
    if c == 0x16c or c == 0x16d:
        return _single(21, SEC_BREVE)
    if c == 0x16e or c == 0x16f:
        return _single(21, SEC_RING)
    if c == 0x170 or c == 0x171:
        return _single(21, SEC_DOUBLE_ACUTE)
    if c == 0x172 or c == 0x173:
        return _single(21, SEC_OGONEK)
    if c == 0x174 or c == 0x175:
        return _single(23, SEC_CIRCUMFLEX)
    if c == 0x176 or c == 0x177:
        return _single(25, SEC_CIRCUMFLEX)
    if c == 0x179 or c == 0x17a:
        return _single(26, SEC_ACUTE)
    if c == 0x17b or c == 0x17c:
        return _single(26, SEC_DOT_ABOVE)
    if c == 0x17d or c == 0x17e:
        return _single(26, SEC_CARON)
    if c == 0x17f:
        return _single(19, SEC_VARIANT)
    if c == 0x1a0 or c == 0x1a1:
        return _single(15, SEC_HORN)
    if c == 0x1af or c == 0x1b0:
        return _single(21, SEC_HORN)
    if c == 0x1cd or c == 0x1ce:
        return _single(1, SEC_CARON)
    if c == 0x1cf or c == 0x1d0:
        return _single(9, SEC_CARON)
    if c == 0x1d1 or c == 0x1d2:
        return _single(15, SEC_CARON)
    if c == 0x1d3 or c == 0x1d4:
        return _single(21, SEC_CARON)
    if c == 0x218 or c == 0x219:
        return _single(19, SEC_COMMA_BELOW)
    if c == 0x21a or c == 0x21b:
        return _single(20, SEC_COMMA_BELOW)
    if c >= 0x1ea0 and c <= 0x1eb7:
        return _single(1, 200 + Int(c - 0x1ea0) // 2)
    if c >= 0x1eb8 and c <= 0x1ec7:
        return _single(5, 200 + Int(c - 0x1eb8) // 2)
    if c >= 0x1ec8 and c <= 0x1ecb:
        return _single(9, 200 + Int(c - 0x1ec8) // 2)
    if c >= 0x1ecc and c <= 0x1ee3:
        return _single(15, 200 + Int(c - 0x1ecc) // 2)
    if c >= 0x1ee4 and c <= 0x1ef1:
        return _single(21, 200 + Int(c - 0x1ee4) // 2)
    if c >= 0x1ef2 and c <= 0x1ef9:
        return _single(25, 200 + Int(c - 0x1ef2) // 2)
    return LatinMap(LM_NONE, 0, 0, 0)
