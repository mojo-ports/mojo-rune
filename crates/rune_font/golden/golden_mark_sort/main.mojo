from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class


@fieldwise_init
struct Slot(CombiningMarkGlyph):
    var id: Int
    var category: UInt8
    var cluster: UInt32

    def mark_class(self) -> UInt8:
        return self.category

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster


def _test(var glyphs: List[Slot], merge: Bool):
    var scratch: List[Slot] = [Slot(800, 0, 808)]
    sort_marks_by_class[Slot](Span(glyphs), scratch, merge)
    var line = String()
    for slot in glyphs:
        line += String(slot.id) + ":" + String(slot.cluster) + " "
    for slot in scratch:
        line += "s" + String(slot.id) + ":" + String(slot.cluster) + " "
    print(line + ".")


def main():
    var categories: List[UInt8] = [0, 1, 17, 255]
    var count = 1
    for length in range(7):
        for code in range(count):
            for mode in range(3):
                var glyphs = List[Slot](capacity=length)
                var remaining = code
                for index in range(length):
                    var cluster = index
                    if mode == 1:
                        cluster = 7 - index // 2
                    elif mode == 2:
                        cluster = (index + 1) // 2
                    glyphs.append(Slot(index, categories[remaining % 4], UInt32(cluster)))
                    remaining = remaining // 4
                _test(glyphs.copy(), False)
                _test(glyphs^, True)
        count *= 4

    var lengths = [31, 32, 33, 64, 257, 512]
    for length in lengths:
        for pattern in range(4):
            var glyphs = List[Slot](capacity=length + 4)
            for index in range(length + 4):
                var category = 0
                if 2 <= index < length + 2 and not (pattern == 3 and index % 35 == 0):
                    if pattern == 0:
                        category = 1 + (index - 2) * 254 // length
                    elif pattern == 1:
                        category = 255 - (index - 2) * 254 // length
                    else:
                        category = 1 + (index * 17) % 255
                glyphs.append(Slot(index, UInt8(category), UInt32((length + 4 - index) // 3)))
            _test(glyphs.copy(), False)
            _test(glyphs^, True)
