from rune_font.indic_category import IndicScript, indic_category
from rune_font.indic_syllable import IndicSyllableGlyph, scan_indic_syllable


@fieldwise_init
struct Slot(IndicSyllableGlyph, Copyable):
    var cp: UInt32
    var category: UInt8

    def indic_codepoint(self) -> UInt32:
        return self.cp

    def indic_category_override(self) -> UInt8:
        return self.category


def main():
    var scripts: List[IndicScript] = [
        IndicScript.Devanagari, IndicScript.Bengali, IndicScript.Gurmukhi,
        IndicScript.Gujarati, IndicScript.Oriya, IndicScript.Tamil, IndicScript.Telugu,
        IndicScript.Kannada, IndicScript.Malayalam, IndicScript.Sinhala,
    ]
    var common: List[UInt32] = [0x200C, 0x200D, 0x25CC]
    for index in range(len(scripts)):
        var script = scripts[index]
        var base = 0x0900 + index * 0x80
        var reps = List[Slot](length=14, fill=Slot(0x61, 0))
        for cp in range(base, base + 0x80):
            var category = Int(indic_category(UInt32(cp), script))
            if reps[category].cp == 0x61:
                reps[category] = Slot(UInt32(cp), 0)
        for cp in common:
            var category = Int(indic_category(cp, script))
            reps[category] = Slot(cp, 0)
        for a in reps:
            for b in reps:
                for c in reps:
                    for d in reps:
                        var glyphs = [a.copy(), b.copy(), c.copy(), d.copy()]
                        print(scan_indic_syllable(Span(glyphs), 0, script))
        var marks: List[Slot] = [
            reps[13].copy(), reps[6].copy(), reps[10].copy(), reps[10].copy(),
            reps[1].copy(), reps[4].copy(), reps[5].copy(), reps[11].copy(), reps[2].copy(),
        ]
        for start in range(len(marks)):
            print(scan_indic_syllable(Span(marks), start, script))

    var script = IndicScript.Devanagari
    for a in range(16):
        for b in range(16):
            for c in range(16):
                for d in range(16):
                    var glyphs = [
                        Slot(0x0915, UInt8(a)), Slot(0x094D, UInt8(b)),
                        Slot(0x0930, UInt8(c)), Slot(0x093F, UInt8(d)),
                    ]
                    print(scan_indic_syllable(Span(glyphs), 0, script))
    var capped = List[Slot](length=520, fill=Slot(0x0902, 0))
    capped[0] = Slot(0x0915, 0)
    var starts = [0, 1, 255, 256, 519]
    for start in starts:
        print(scan_indic_syllable(Span(capped), start, script))
