from rune_font.arabic_joining import compute_joining_masks, joining_type, JoiningType
from rune_font.combining_class import (
    hebrew_combining_class,
    thai_combining_class,
    tibetan_combining_class,
)
from rune_font.hangul import compose_syllable, decompose_syllable, is_hangul_syllable
from rune_font.indic_category import IndicScript, indic_category


def _category_digit(category: JoiningType) -> String:
    match category:
        case JoiningType.NonJoining:
            return "0"
        case JoiningType.LeftJoining:
            return "1"
        case JoiningType.RightJoining:
            return "2"
        case JoiningType.DualJoining:
            return "3"
        case JoiningType.JoinCausing:
            return "4"
        case JoiningType.Transparent:
            return "5"


def main():
    for block in range(0x1100):
        var line = String()
        var start = block * 256
        for cp in range(start, start + 256):
            if cp < 0xD800 or cp >= 0xE000:
                line += _category_digit(joining_type(UInt32(cp)))
        print(line)

    var alphabet: List[UInt32] = [
        0x78,
        0xA872,
        0x627,
        0x628,
        0x710,
        0x715,
        0x64E,
        0x200D,
        0x200C,
        0x640,
        0xE0100,
        0xE0020,
    ]
    var chars: List[UInt32] = [0, 0, 0, 0]
    var masks: List[UInt32] = [255, 255, 255, 255, 255]
    for mode in range(2):
        for a in alphabet:
            chars[0] = a
            for b in alphabet:
                chars[1] = b
                for c in alphabet:
                    chars[2] = c
                    for d in alphabet:
                        chars[3] = d
                        compute_joining_masks(
                            Span(chars), mode == 1, Span(masks)
                        )
                        print(masks[0], masks[1], masks[2], masks[3], masks[4])

    var scripts: List[IndicScript] = [
        IndicScript.Devanagari,
        IndicScript.Bengali,
        IndicScript.Gurmukhi,
        IndicScript.Gujarati,
        IndicScript.Oriya,
        IndicScript.Tamil,
        IndicScript.Telugu,
        IndicScript.Kannada,
        IndicScript.Malayalam,
        IndicScript.Sinhala,
    ]
    var common: List[UInt32] = [0x200C, 0x200D, 0x25CC]
    for script in scripts:
        for cp in range(0x08FF, 0x0E01):
            print(indic_category(UInt32(cp), script))
        for cp in common:
            print(indic_category(cp, script))


    # Include the entire syllable range and its boundaries.
    for value in range(0xABFF, 0xD800):
        var cp = UInt32(value)
        var parts = decompose_syllable(cp)
        var classified = Int(is_hangul_syllable(cp))
        if parts:
            var jamo = parts.value().copy()
            var trailing = jamo.trailing.value() if jamo.trailing else UInt32(0)
            var composed = compose_syllable(jamo.leading, jamo.vowel, jamo.trailing)
            print(
                classified, jamo.leading, jamo.vowel, trailing,
                composed.value() if composed else UInt32(0),
            )
        else:
            print(classified)

    # Exercise invalid Jamo on every axis along with the valid range.
    for leading in range(0x10FF, 0x1114):
        for vowel in range(0x1160, 0x1177):
            var lv = compose_syllable(
                UInt32(leading), UInt32(vowel), Optional[UInt32]()
            )
            print(lv.value() if lv else UInt32(0))
            for trailing in range(0x11A6, 0x11C4):
                var lvt = compose_syllable(
                    UInt32(leading), UInt32(vowel), Optional[UInt32](UInt32(trailing))
                )
                print(lvt.value() if lvt else UInt32(0))

    for value in range(0x110000):
        if value < 0xD800 or value >= 0xE000:
            var cp = UInt32(value)
            print(
                hebrew_combining_class(cp),
                thai_combining_class(cp),
                tibetan_combining_class(cp),
            )
