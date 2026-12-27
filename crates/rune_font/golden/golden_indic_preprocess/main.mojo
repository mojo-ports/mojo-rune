from rune_font.indic_category import IndicScript
from rune_font.indic_matras import IndicMatraCmap
from rune_font.indic_preprocess import IndicPreprocessGlyph, preprocess_indic


@fieldwise_init
struct TestCmap(IndicMatraCmap):
    var mode: Int

    def map(self, cp: UInt32) -> Optional[UInt16]:
        if self.mode == 2:
            return UInt16(0)
        if (
            self.mode == 1 or self.mode == 3 and cp % 2 == 0
            or self.mode == 4 and cp % 2 != 0 or self.mode == 5 and cp != 0x0DD9
            or self.mode == 6 and cp != 0x0DDC
        ):
            return UInt16(cp)
        return Optional[UInt16]()


@fieldwise_init
struct Slot(IndicPreprocessGlyph):
    var gid: UInt16
    var cp: UInt32
    var category: UInt8
    var position: UInt8
    var syllable: UInt8
    var cluster: UInt32

    def indic_codepoint(self) -> UInt32:
        return self.cp

    def indic_category_override(self) -> UInt8:
        return self.category

    def with_indic_character(self, cp: UInt32, gid: UInt16, category: UInt8) -> Self:
        return Self(gid, cp, category, self.position, self.syllable, self.cluster)

    def set_indic_syllable(mut self, syllable: UInt8, category: UInt8, position: UInt8):
        self.syllable = syllable
        self.category = category
        self.position = position


def _slots_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid) + ":"
            + String(slot.category) + ":" + String(slot.position) + ":"
            + String(slot.syllable) + ":" + String(slot.cluster) + " "
        )
    return line + "|"


def _test(script: IndicScript, chars: Span[UInt32, _], mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for index in range(len(chars)):
        glyphs.append(
            Slot(UInt16(300 + index), chars[index], UInt8(6 if len(chars) < 256 and index % 4 == 1 else 0), 19, 114, UInt32(100 + index // 2))
        )
    var scratch: List[Slot] = [Slot(87, 0x78, 8, 5, 31, 34)]
    var success = 1
    try:
        preprocess_indic(TestCmap(mode), glyphs, scratch, script, limit)
    except:
        success = 0
    print(String(success) + " " + _slots_text(glyphs) + _slots_text(scratch))


def main():
    var scripts: List[IndicScript] = [
        IndicScript.Devanagari, IndicScript.Bengali, IndicScript.Gurmukhi,
        IndicScript.Gujarati, IndicScript.Oriya, IndicScript.Tamil, IndicScript.Telugu,
        IndicScript.Kannada, IndicScript.Malayalam, IndicScript.Sinhala,
    ]
    var limits = [0, 3, 9]
    for index in range(len(scripts)):
        var base = 0x0900 + index * 0x80
        for cp in range(base - 1, base + 0x81):
            var chars: List[UInt32] = [UInt32(base + 5), UInt32(cp), UInt32(cp)]
            for mode in range(7):
                for limit in limits:
                    _test(scripts[index], Span(chars), mode, limit)
    var empty = List[UInt32]()
    _test(IndicScript.Sinhala, Span(empty), 1, 0)
    var sinhala: List[UInt32] = [0x0D9A, 0x0DDA, 0x0DDD, 0x0DDE]
    _test(IndicScript.Sinhala, Span(sinhala), 1, 12)
    var latin = List[UInt32](length=520, fill=0x61)
    _test(IndicScript.Devanagari, Span(latin), 1, 0)
    var capped = List[UInt32](length=520, fill=0x0902)
    capped[0] = 0x0915
    _test(IndicScript.Devanagari, Span(capped), 1, 520)
