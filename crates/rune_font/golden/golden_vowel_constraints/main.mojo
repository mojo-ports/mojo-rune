from rune_font.use_vowel_constraints import vowel_constraint_insertions


def _print_insertions(script: String, chars: Span[UInt32, _], dotted: Bool):
    var line = String()
    for index in vowel_constraint_insertions(script, chars, dotted):
        line += String(index)
        line += " "
    print(line + ".")


def main():
    var scripts: List[String] = [
        "dev3", "bng3", "gur3", "gjr3", "ory3", "tml3", "tel3", "knd3",
        "mlm3", "brah", "khoj", "sind", "tirh", "modi", "takr",
    ]
    var bases = [
        0x900, 0x980, 0xA00, 0xA80, 0xB00, 0xB80, 0xC00, 0xC80,
        0xD00, 0x11000, 0x11200, 0x11280, 0x11480, 0x11600, 0x11680,
    ]
    var pair: List[UInt32] = [0, 0]
    for index in range(len(scripts)):
        var base = bases[index]
        for a in range(base, base + 128):
            pair[0] = UInt32(a)
            for b in range(base, base + 128):
                pair[1] = UInt32(b)
                _print_insertions(scripts[index], Span(pair), True)

    var overlap: List[UInt32] = [0x0930, 0x094D, 0x0907, 0x0905, 0x0945, 0x0906]
    for a in overlap:
        for b in overlap:
            for c in overlap:
                var chars = [a, b, c, a, b, c]
                _print_insertions("dev3", Span(chars), True)

    pair = [0x0905, 0x0945]
    _print_insertions("dev3", Span(pair), False)
    _print_insertions("dev3", Span(pair), False)
    _print_insertions("deva", Span(pair), True)
    var empty = List[UInt32]()
    _print_insertions("dev3", Span(empty), True)
    var single: List[UInt32] = [0x0930]
    _print_insertions("dev3", Span(single), True)
