from rune_font.khmer_matras import KhmerMatraGlyph, split_khmer_matras


@fieldwise_init
struct Slot(KhmerMatraGlyph):
    var glyph_id: UInt16
    var cp: UInt32
    var cluster: Int
    var mask: Int

    def matra_codepoint(self) -> UInt32:
        return self.cp

    def matra_glyph_id(self) -> UInt16:
        return self.glyph_id

    def with_matra_character(self, cp: UInt32, glyph_id: UInt16) -> Self:
        return Self(glyph_id, cp, self.cluster, self.mask)


def _slot(index: Int, cp: UInt32, mapped: Bool) -> Slot:
    return Slot(UInt16(100 + index) if mapped else UInt16(0), cp, 29 - index, 1 << index)


def _slot_text(slots: List[Slot]) -> String:
    var result = String()
    for slot in slots:
        result += (
            String(slot.cp) + ":" + String(slot.glyph_id) + ":"
            + String(slot.cluster) + ":" + String(slot.mask) + " "
        )
    return result + "|"


def main():
    var sources: List[UInt32] = [
        0x1780, 0x17BD, 0x17BE, 0x17BF, 0x17C0, 0x17C1, 0x17C3,
        0x17C4, 0x17C5, 0x17C6,
    ]
    for mode in range(3):
        var prefix: UInt16 = 301 if mode == 2 else 0
        for a in sources:
            for b in sources:
                for c in sources:
                    for mask in range(8):
                        for limit in range(7):
                            var glyphs: List[Slot] = [
                                _slot(0, a, mask & 1 != 0),
                                _slot(1, b, mask & 2 != 0),
                                _slot(2, c, mask & 4 != 0),
                            ]
                            var scratch: List[Slot] = [_slot(7, 0x61, True)]
                            var ok = 1
                            try:
                                split_khmer_matras(prefix, glyphs, scratch, limit)
                            except:
                                ok = 0
                            print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))
