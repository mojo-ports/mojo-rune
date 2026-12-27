from rune_font.khmer_syllable import (
    is_khmer_split_matra,
    khmer_category,
    scan_khmer_syllable,
)


def _print_category(cp: UInt32):
    print(khmer_category(cp), Int(is_khmer_split_matra(cp)))


def _print_scan(chars: Span[UInt32, _], start: Int):
    var result = scan_khmer_syllable(chars, start)
    print(result[0], Int(result[1]))


def main():
    for cp in range(0x177F, 0x1800):
        _print_category(UInt32(cp))
    var common: List[UInt32] = [0xA0, 0x200C, 0x200D, 0x25CC]
    for cp in common:
        _print_category(cp)

    var reps: List[UInt32] = [
        0x61, 0x1780, 0x17A3, 0x17D2, 0x200C, 0x200D, 0xA0, 0x25CC,
        0x179A, 0x17B7, 0x17BB, 0x17C1, 0x17B6, 0x17C9, 0x17C6, 0x17C7,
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
        0x1780, 0x17C9, 0x17D2, 0x179A, 0x17C6, 0x17C1, 0x17BB,
        0x200D, 0x17B7, 0x17B6, 0x17D2, 0x1780, 0x17C7,
    ]
    for start in range(len(longer) + 2):
        _print_scan(Span(longer), start)
    var capped = List[UInt32](capacity=520)
    capped.append(0x1780)
    for _ in range(519):
        capped.append(0x17C7)
    var starts = [0, 1, 255, 256, 257, 519, 520, 521]
    for start in starts:
        _print_scan(Span(capped), start)
