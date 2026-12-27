from rune_font.myanmar_preprocess import MyanmarPreprocessGlyph, preprocess_myanmar
from rune_unicode.normalize import canonical_combining_class


@fieldwise_init
struct Slot(MyanmarPreprocessGlyph):
    var cp: UInt32
    var cluster: UInt32
    var id: Int
    var syllable: UInt8
    var category: UInt8
    var position: UInt8

    def mark_class(self) -> UInt8:
        return canonical_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster

    def myanmar_codepoint(self) -> UInt32:
        return self.cp

    def set_myanmar_syllable(mut self, syllable: UInt8, category: UInt8, position: UInt8):
        self.syllable = syllable
        self.category = category
        self.position = position


def _test(chars: Span[UInt32, _], mode: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for index in range(len(chars)):
        var cluster = index
        if mode == 1:
            cluster = len(chars) - index // 2
        elif mode == 2:
            cluster = (index + 1) // 3
        glyphs.append(Slot(chars[index], UInt32(cluster), index, 41, 93, 12))
    var scratch: List[Slot] = [Slot(0x78, 88, 999, 0, 0, 0)]
    preprocess_myanmar[Slot](Span(glyphs), scratch)
    var line = String()
    for glyph in glyphs:
        line += (
            String(glyph.id) + ":" + String(glyph.cluster) + ":" + String(glyph.syllable)
            + ":" + String(glyph.category) + ":" + String(glyph.position) + " "
        )
    for glyph in scratch:
        line += "s" + String(glyph.id) + ":" + String(glyph.cluster) + " "
    print(line + ".")


def main():
    var reps: List[UInt32] = [
        0x61, 0x1000, 0x1021, 0x1037, 0x1039, 0x200C, 0x200D, 0x1038,
        0x1032, 0x1040, 0x25CC, 0x1004, 0x102D, 0x102F, 0x1031, 0x102B,
        0x103A, 0x103E, 0x103C, 0x103D, 0x103B, 0x1060, 0x1063, 0xFE00,
    ]
    for a in reps:
        for b in reps:
            for c in reps:
                var chars = [a, b, c]
                for mode in range(3):
                    _test(Span(chars), mode)
    var empty = List[UInt32]()
    _test(Span(empty), 0)
    var kinzi: List[UInt32] = [
        0x1004, 0x103A, 0x1039, 0x1000, 0xFE00, 0x103C, 0x1031, 0x1037, 0x103A, 0x200C,
    ]
    _test(Span(kinzi), 1)
    var lengths = [31, 32, 33, 520]
    for length in lengths:
        var marks = List[UInt32](capacity=length)
        for index in range(length):
            marks.append(UInt32(0x103A if index % 2 == 0 else 0x1037))
        _test(Span(marks), 1)
    var latin = List[UInt32](length=520, fill=0x61)
    _test(Span(latin), 0)
    var capped = List[UInt32](length=520, fill=0x1038)
    _test(Span(capped), 2)
