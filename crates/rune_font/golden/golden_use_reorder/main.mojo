from rune_font.use_reorder import UseReorderGlyph, reorder_use_syllables


@fieldwise_init
struct Slot(UseReorderGlyph):
    var id: Int
    var cluster: UInt32
    var category: UInt8
    var lig_id: UInt16
    var lig_comp: UInt8
    var syllable: UInt8

    def use_cluster(self) -> UInt32:
        return self.cluster

    def set_use_cluster(mut self, value: UInt32):
        self.cluster = value

    def is_use_pre(self) -> Bool:
        return (self.category == 22 or self.category == 23) and self.lig_comp == 0

    def use_syllable_tag(self) -> UInt8:
        return self.syllable

    def use_syllable_kind(self) -> UInt8:
        return self.syllable

    def use_category(self) -> UInt8:
        return self.category

    def use_lig_id(self) -> UInt16:
        return self.lig_id

    def use_lig_comp(self) -> UInt8:
        return self.lig_comp

    def set_use_category(mut self, category: UInt8):
        self.category = category


def emit(length: Int, pattern: Int):
    var slots = List[Slot](capacity=length)
    var state = UInt32(0x58311 + length * 29 + pattern * 313)
    for i in range(length):
        state = state * 1664525 + 1013904223
        var category = UInt8((state >> 24) % 10)
        if category == 0:
            category = 22
        elif category == 1:
            category = 23
        elif category == 2:
            category = 12
        elif category == 3:
            category = 18
        elif category == 4:
            category = 24
        var lig_id = UInt16((state >> 5) & 1)
        var lig_comp = UInt8((state >> 7) & 1)
        var cluster = UInt32((state >> 11) % UInt32(length + 11))
        if pattern == 1:
            cluster = UInt32(length - i // 3)
        elif pattern == 2:
            cluster = UInt32(i // 2)
        if pattern == 2 and i == 0:
            category = 18
        if pattern == 1 and i % 11 == 6:
            category = 12
        slots.append(Slot(i, cluster, category, lig_id, lig_comp, 3))
    var scratch: List[Slot] = [Slot(999, 88, 1, 0, 0, 0)]
    reorder_use_syllables[Slot](Span(slots), scratch)
    for slot in slots:
        print(String(slot.id) + ":" + String(slot.cluster) + " ", end="")
    print("|")


def main():
    var lengths = [2, 3, 8, 31, 32, 33, 40, 64, 91]
    for length in lengths:
        for pattern in range(3):
            emit(length, pattern)
