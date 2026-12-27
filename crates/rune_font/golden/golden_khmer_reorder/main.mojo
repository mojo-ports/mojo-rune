from rune_font.khmer_reorder import KhmerReorderGlyph, reorder_khmer_syllable


@fieldwise_init
struct Slot(KhmerReorderGlyph):
    var category: UInt8
    var cluster: UInt32
    var mask: UInt32
    var id: Int

    def khmer_category(self) -> UInt8:
        return self.category

    def khmer_cluster(self) -> UInt32:
        return self.cluster

    def set_khmer_cluster(mut self, cluster: UInt32):
        self.cluster = cluster

    def add_khmer_mask(mut self, mask: UInt32):
        self.mask |= mask


def _cluster(index: Int, mode: Int) -> UInt32:
    match mode:
        case 0:
            return UInt32(index)
        case 1:
            return UInt32(7 - index)
        case 2:
            return UInt32(index // 2)
        case 3:
            return UInt32(7 - index // 3)
        case _:
            return UInt32(index % 3)


def main():
    var categories: List[UInt8] = [0, 1, 3, 8, 11]
    var count = 1
    for length in range(7):
        for code in range(count):
            for mode in range(5):
                var glyphs = List[Slot](capacity=length)
                var remaining = code
                for index in range(length):
                    glyphs.append(
                        Slot(
                            categories[remaining % 5],
                            _cluster(index, mode),
                            UInt32(1) << UInt32(index),
                            index,
                        )
                    )
                    remaining = remaining // 5
                reorder_khmer_syllable[Slot](Span(glyphs))
                var line = String()
                for glyph in glyphs:
                    line += (
                        String(glyph.id) + ":" + String(glyph.cluster) + ":"
                        + String(glyph.mask) + " "
                    )
                print(line + ".")
        count *= 5
