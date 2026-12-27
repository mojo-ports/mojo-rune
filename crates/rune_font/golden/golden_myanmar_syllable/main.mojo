from rune_font.myanmar_syllable import scan_myanmar_syllable


def _print_scan(chars: Span[UInt32, _], start: Int):
    var result = scan_myanmar_syllable(chars, start)
    print(result[0], Int(result[1]))


def main():
    var reps: List[UInt32] = [
        0x61, 0x1000, 0x1021, 0x1037, 0x1039, 0x200C, 0x200D, 0x1038,
        0x1032, 0x1040, 0x25CC, 0x1004, 0x102D, 0x102F, 0x1031, 0x102B,
        0x103A, 0x103E, 0x103C, 0x103D, 0x103B, 0x1060, 0x1063, 0xFE00,
    ]
    var chars: List[UInt32] = [0, 0, 0, 0]
    for a in reps:
        chars[0] = a
        for b in reps:
            chars[1] = b
            for c in reps:
                chars[2] = c
                for d in reps:
                    chars[3] = d
                    _print_scan(Span(chars), 0)

    var longer: List[UInt32] = [
        0x1004, 0x103A, 0x1039, 0x1000, 0xFE00, 0x1039, 0x1021, 0xFE00,
        0x103B, 0x103A, 0x103C, 0x103D, 0x103E, 0x1060, 0x103A, 0x1031, 0xFE00,
        0x102D, 0x102F, 0x1032, 0x1037, 0x103A, 0x102B, 0x103E, 0x1060, 0x103A,
        0x102D, 0x1032, 0x1037, 0x103A, 0x1038, 0x1063, 0x1032, 0x1037, 0x103A,
        0x200D, 0x61,
    ]
    for start in range(len(longer) + 2):
        _print_scan(Span(longer), start)
    var capped = List[UInt32](length=520, fill=0x1038)
    capped[0] = 0x1000
    var starts = [0, 1, 255, 256, 257, 519, 520, 521]
    for start in starts:
        _print_scan(Span(capped), start)
