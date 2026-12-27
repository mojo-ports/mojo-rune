from rune_font.khmer_preprocess import KhmerPreprocessGlyph, preprocess_khmer


@fieldwise_init
struct Slot(KhmerPreprocessGlyph):
    var glyph_id: UInt16
    var cp: UInt32
    var cluster: UInt32
    var mask: UInt32
    var syllable: UInt8
    var category: UInt8

    def matra_codepoint(self) -> UInt32:
        return self.cp

    def matra_glyph_id(self) -> UInt16:
        return self.glyph_id

    def with_matra_character(self, cp: UInt32, glyph_id: UInt16) -> Self:
        return Self(glyph_id, cp, self.cluster, self.mask, self.syllable, self.category)

    def khmer_category(self) -> UInt8:
        return self.category

    def khmer_cluster(self) -> UInt32:
        return self.cluster

    def set_khmer_cluster(mut self, cluster: UInt32):
        self.cluster = cluster

    def add_khmer_mask(mut self, mask: UInt32):
        self.mask |= mask

    def set_khmer_syllable(mut self, syllable: UInt8, category: UInt8):
        self.syllable = syllable
        self.category = category


def _slot_text(slots: List[Slot]) -> String:
    var result = String()
    for slot in slots:
        result += (
            String(slot.cp) + ":" + String(slot.glyph_id) + ":"
            + String(slot.cluster) + ":" + String(slot.mask) + ":"
            + String(slot.syllable) + ":" + String(slot.category) + " "
        )
    return result + "|"


def _test(chars: Span[UInt32, _], prefix: UInt16, mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for index in range(len(chars)):
        var gid = UInt16(0) if mode == 2 and index % 2 == 0 else UInt16(100 + index)
        var cluster = UInt32(len(chars) - index // 2) if mode == 1 else UInt32(index)
        var mask = UInt32(1) << UInt32(index % 8)
        glyphs.append(Slot(gid, chars[index], cluster, mask, 42, 91))
    var scratch: List[Slot] = [Slot(11, 0x78, 87, 9, 41, 31)]
    var ok = 1
    try:
        preprocess_khmer(prefix, glyphs, scratch, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    var sources: List[UInt32] = [0x61, 0x1780, 0x179A, 0x17C1, 0x17C4, 0x17D2, 0x17C7, 0x200D]
    var limits = [3, 4, 8]
    for a in sources:
        for b in sources:
            for c in sources:
                for d in sources:
                    var chars = [a, b, c, d]
                    for mode in range(3):
                        var prefix = UInt16(0) if mode == 0 else UInt16(301)
                        for limit in limits:
                            _test(Span(chars), prefix, mode, limit)

    var chars = List[UInt32](capacity=520)
    _test(Span(chars), 301, 0, 0)
    for _ in range(520):
        chars.append(0x61)
    _test(Span(chars), 301, 0, 520)
    for index in range(520):
        chars[index] = 0x17C7
    _test(Span(chars), 301, 0, 520)
    chars.clear()
    for _ in range(260):
        chars.append(0x17C4)
    _test(Span(chars), 301, 1, 520)
