from arabic_joining import compute_joining_masks, joining_type, JoiningType
from indic_category import IndicScript, indic_category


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
