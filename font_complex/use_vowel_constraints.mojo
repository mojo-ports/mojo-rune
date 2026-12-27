# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/vowel_constraints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Dotted-circle insertion positions for disallowed USE vowel sequences."""


def _constrained_pair(script: String, a: UInt32, b: UInt32) -> Bool:
    match script:
        case "dev3":
            return (
                a == 0x0905
                and (b == 0x093A or b == 0x093B or b == 0x093E or b == 0x0945
                     or b == 0x0946 or 0x0949 <= b <= 0x094C or b == 0x094F
                     or b == 0x0956 or b == 0x0957)
                or a == 0x0906 and (b == 0x093A or 0x0945 <= b <= 0x0948)
                or a == 0x0909 and b == 0x0941
                or a == 0x090F and 0x0945 <= b <= 0x0947
            )
        case "bng3":
            return (
                a == 0x0985 and b == 0x09BE
                or a == 0x098B and b == 0x09C3
                or a == 0x098C and b == 0x09E2
            )
        case "gur3":
            return (
                a == 0x0A05 and (b == 0x0A3E or b == 0x0A48 or b == 0x0A4C)
                or a == 0x0A72 and (b == 0x0A3F or b == 0x0A40 or b == 0x0A47)
                or a == 0x0A73 and (b == 0x0A41 or b == 0x0A42 or b == 0x0A4B)
            )
        case "gjr3":
            return (
                a == 0x0A85
                and (b == 0x0ABE or b == 0x0AC5 or 0x0AC7 <= b <= 0x0AC9
                     or b == 0x0ACB or b == 0x0ACC)
                or a == 0x0AC5 and b == 0x0ABE
            )
        case "ory3":
            return a == 0x0B05 and b == 0x0B3E or (a == 0x0B0F or a == 0x0B13) and b == 0x0B57
        case "tml3":
            return a == 0x0B85 and b == 0x0BC2
        case "tel3":
            return (
                a == 0x0C12 and (b == 0x0C4C or b == 0x0C55)
                or (a == 0x0C3F or a == 0x0C46 or a == 0x0C4A) and b == 0x0C55
            )
        case "knd3":
            return (a == 0x0C89 or a == 0x0C8B) and b == 0x0CBE or a == 0x0C92 and b == 0x0CCC
        case "mlm3":
            return (
                (a == 0x0D07 or a == 0x0D09) and b == 0x0D57
                or a == 0x0D0E and b == 0x0D46
                or a == 0x0D12 and (b == 0x0D3E or b == 0x0D57)
            )
        case "brah":
            return (
                a == 0x11005 and b == 0x11038
                or a == 0x1100B and b == 0x1103E
                or a == 0x1100F and b == 0x11042
            )
        case "khoj":
            return (
                a == 0x11200 and (b == 0x1122C or b == 0x11231 or b == 0x11233)
                or a == 0x11206 and b == 0x1122C
                or a == 0x1122C and (b == 0x11230 or b == 0x11231)
                or a == 0x11240 and b == 0x1122E
            )
        case "sind":
            return a == 0x112B0 and (b == 0x112E0 or 0x112E5 <= b <= 0x112E8)
        case "tirh":
            return (
                a == 0x11481 and b == 0x114B0
                or (a == 0x1148B or a == 0x1148D) and b == 0x114BA
                or a == 0x114AA and (b == 0x114B5 or b == 0x114B6)
            )
        case "modi":
            return (a == 0x11600 or a == 0x11601) and (b == 0x11639 or b == 0x1163A)
        case "takr":
            return (
                a == 0x11680 and (b == 0x116AD or b == 0x116B4 or b == 0x116B5)
                or a == 0x11686 and b == 0x116B2
            )
        case _:
            return False


def vowel_constraint_insertions(
    script: String, chars: Span[UInt32, _], has_dotted_circle: Bool
) -> List[Int]:
    """Return original input indices before which to insert U+25CC."""
    var insertions = List[Int]()
    if not has_dotted_circle:
        return insertions^

    var index = 0
    while index + 1 < len(chars):
        var a = chars[index]
        var b = chars[index + 1]
        if (
            script == "dev3" and a == 0x0930 and b == 0x094D
            and index + 2 < len(chars) and chars[index + 2] == 0x0907
        ):
            insertions.append(index + 2)
            index += 3
        elif _constrained_pair(script, a, b):
            insertions.append(index + 1)
            index += 2
        else:
            index += 1
    return insertions^
