from rune_font.myanmar_reorder import MyanmarReorderGlyph, reorder_myanmar


@fieldwise_init
struct Slot(MyanmarReorderGlyph):
    var id: Int
    var syllable_tag: UInt8
    var category_tag: UInt8
    var position_tag: UInt8
    var cluster_tag: UInt32

    def syllable_id(self) -> UInt8:
        return self.syllable_tag

    def category(self) -> UInt8:
        return self.category_tag

    def position(self) -> UInt8:
        return self.position_tag

    def set_position(mut self, position: UInt8):
        self.position_tag = position

    def cluster(self) -> UInt32:
        return self.cluster_tag

    def set_cluster(mut self, cluster: UInt32):
        self.cluster_tag = cluster


def _test(categories: Span[UInt8, _], mode: Int):
    var slots = List[Slot](capacity=len(categories))
    for index in range(len(categories)):
        var syllable = UInt8(2 if mode == 2 and index >= 2 else 1)
        var category = categories[index]
        if mode == 2 and index < 2:
            category |= 0x80
        var cluster = len(categories) - index // 2 if mode == 1 else index
        slots.append(Slot(index, syllable, category, 4, UInt32(cluster)))
    var scratch: List[Slot] = [Slot(999, 0, 0, 2, 33)]
    reorder_myanmar[Slot](Span(slots), scratch)
    var line = String()
    for slot in slots:
        line += String(slot.id) + ":" + String(slot.cluster_tag) + ":" + String(slot.position_tag) + " "
    for slot in scratch:
        line += "s" + String(slot.id) + ":" + String(slot.cluster_tag) + ":" + String(slot.position_tag) + " "
    print(line + ".")


def main():
    var cats: List[UInt8] = [0, 1, 4, 8, 11, 13, 14, 16, 18, 23]
    for a in cats:
        for b in cats:
            for c in cats:
                for d in cats:
                    var categories = [a, b, c, d]
                    for mode in range(3):
                        _test(Span(categories), mode)
    var empty = List[UInt8]()
    _test(Span(empty), 0)
    var first: List[UInt8] = [11, 16, 4, 1, 14, 23, 23, 14, 23, 18, 13, 8, 13, 0]
    var second: List[UInt8] = [14, 23, 14, 23, 0, 1, 13]
    var third: List[UInt8] = [1, 0, 0, 0]
    var lengths = [31, 32, 33, 64, 256]
    for length in lengths:
        for pattern in range(3):
            var categories = List[UInt8](capacity=length)
            for index in range(length):
                if pattern == 0:
                    categories.append(first[index % len(first)])
                elif pattern == 1:
                    categories.append(second[index % len(second)])
                else:
                    categories.append(third[index % len(third)])
            _test(Span(categories), 1)
