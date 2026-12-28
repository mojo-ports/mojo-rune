from rune_font.otl import GlyphInfo
from rune_font.use_syllable import find_use_syllables


def emit(categories: Span[UInt8, _], mode: Int):
    var glyphs = List[GlyphInfo](capacity=len(categories))
    for i in range(len(categories)):
        var glyph = GlyphInfo(UInt16(100 + i), UInt32(i))
        glyph.codepoint = UInt32(0x0915)
        if mode == 1 and i % 3 == 1:
            glyph.codepoint = 0x0301
        elif mode == 2 and i % 5 == 4:
            glyph.codepoint = 0x200D
        glyph.indic_cat = categories[i]
        glyphs.append(glyph)
    var broken = find_use_syllables(Span(glyphs))
    for category in categories:
        print(String(category) + ",", end="")
    print(" ", end="")
    print(String(Int(broken)) + " ", end="")
    for glyph in glyphs:
        print(String(glyph.syllable) + ":" + String(glyph.indic_pos) + " ", end="")
    print("|")


def main():
    var categories: List[UInt8] = [
        0, 1, 4, 5, 6, 11, 12, 13, 14, 16, 18, 22, 23, 24, 25, 26, 27, 28,
        29, 30, 31, 32, 33, 34, 35, 37, 38, 39, 41, 42, 43, 44, 45, 46, 47,
        48, 49, 50, 51, 52, 53, 54, 55, 56,
    ]
    var empty = List[UInt8]()
    emit(Span(empty), 0)
    for category in categories:
        var one: List[UInt8] = [category]
        emit(Span(one), 0)
        for next in categories:
            var pair: List[UInt8] = [category, next]
            emit(Span(pair), 1)
    for length in [3, 8, 31, 32, 33, 64, 255, 256, 257, 600]:
        for mode in range(3):
            var seq = List[UInt8](capacity=length)
            for i in range(length):
                var category = categories[(i * 7 + mode * 13 + length) % len(categories)]
                if mode == 1 and i % 5 == 0:
                    category = 6
                elif mode == 2 and i % 7 == 0:
                    category = 14
                seq.append(category)
            emit(Span(seq), mode)
