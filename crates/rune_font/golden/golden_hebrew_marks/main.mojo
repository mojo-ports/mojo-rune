from rune_font.combining_class import hebrew_combining_class
from rune_font.hebrew_marks import reorder_hebrew_marks
from rune_font.mark_sort import CombiningMarkGlyph


@fieldwise_init
struct Slot(CombiningMarkGlyph):
    var cp: UInt32
    var cluster: UInt32
    var id: Int

    def mark_class(self) -> UInt8:
        return hebrew_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster


def _test(cps: Span[UInt32, _], mode: Int):
    var glyphs = List[Slot](capacity=len(cps))
    for index in range(len(cps)):
        var cluster = index
        if mode == 1:
            cluster = len(cps) - index // 2
        elif mode == 2:
            cluster = (index + 1) // 3
        glyphs.append(Slot(cps[index], UInt32(cluster), index))
    var scratch: List[Slot] = [Slot(0x78, 7, 9)]
    reorder_hebrew_marks[Slot](Span(glyphs), scratch)
    var line = String()
    for slot in glyphs:
        line += String(slot.id) + ":" + String(slot.cluster) + " "
    for slot in scratch:
        line += "s" + String(slot.id) + ":" + String(slot.cluster) + " "
    print(line + ".")


def main():
    var alphabet: List[UInt32] = [
        0x05D0, 0x05B7, 0x05B8, 0x05B0, 0x05B4, 0x05BD, 0x05A3, 0x05BC, 0x05C1,
    ]
    for a in alphabet:
        for b in alphabet:
            for c in alphabet:
                for d in alphabet:
                    var cps = [a, b, c, d]
                    for mode in range(3):
                        _test(Span(cps), mode)

    var lengths = [0, 1, 31, 32, 33, 64, 257]
    var ascending: List[UInt32] = [
        0x05C1, 0x05BC, 0x05B7, 0x05B8, 0x05B0, 0x05B4, 0x05BD, 0x05A3,
    ]
    for length in lengths:
        for pattern in range(4):
            var cps = List[UInt32](capacity=length + 2)
            for i in range(length + 2):
                var cp = UInt32(0x05D0)
                if i != 0 and i != length + 1 and not (pattern == 3 and i % 35 == 0):
                    if pattern == 0:
                        cp = ascending[(i - 1) * len(ascending) // length]
                    elif pattern == 1:
                        cp = ascending[(length - i) * len(ascending) // length]
                    else:
                        cp = ascending[(i * 5) % len(ascending)]
                cps.append(cp)
            for mode in range(3):
                _test(Span(cps), mode)
