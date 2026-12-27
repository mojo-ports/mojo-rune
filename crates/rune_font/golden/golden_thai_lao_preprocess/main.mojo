from rune_font.combining_class import thai_combining_class
from rune_font.thai_lao_preprocess import (
    ThaiLaoPreprocessCmap,
    ThaiLaoPreprocessGlyph,
    preprocess_thai_lao,
)


@fieldwise_init
struct TestCmap(ThaiLaoPreprocessCmap):
    var mode: Int

    def map(self, cp: UInt32) -> UInt16:
        var mapped = False
        if cp == 0x0E32 or cp == 0x0E4D:
            mapped = self.mode & 1 != 0
        elif cp == 0x0EB2 or cp == 0x0ECD:
            mapped = self.mode & 2 != 0
        elif 0xF700 <= cp <= 0xF71A:
            mapped = self.mode & 4 != 0
        elif 0xF884 <= cp <= 0xF89E:
            mapped = self.mode & 8 != 0
        return UInt16(cp) if mapped else UInt16(0)


@fieldwise_init
struct Slot(ThaiLaoPreprocessGlyph):
    var cp: UInt32
    var gid: UInt16
    var cluster_id: UInt32
    var source: Int

    def codepoint(self) -> UInt32:
        return self.cp

    def cluster(self) -> UInt32:
        return self.cluster_id

    def set_cluster(mut self, cluster: UInt32):
        self.cluster_id = cluster

    def with_character(self, cp: UInt32, gid: UInt16) -> Self:
        return Self(cp, gid, self.cluster_id, self.source)

    def mark_class(self) -> UInt8:
        return thai_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster_id

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster_id = cluster

    def glyph_id(self) -> UInt16:
        return self.gid

    def set_glyph_id(mut self, glyph_id: UInt16):
        self.gid = glyph_id


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid) + ":"
            + String(slot.cluster_id) + ":" + String(slot.source) + " "
        )
    return line + "|"


def _test(cps: Span[UInt32, _], mode: Int, flags: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(cps))
    for index in range(len(cps)):
        var cluster = index if mode % 2 == 0 else len(cps) - index // 2
        glyphs.append(Slot(cps[index], UInt16(index + 100), UInt32(cluster), index))
    var scratch: List[Slot] = [Slot(0x78, 555, 70, 777)]
    var ok = 1
    try:
        preprocess_thai_lao(TestCmap(mode), glyphs, scratch, flags & 1 != 0, flags & 2 != 0, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    var reps: List[UInt32] = [0x61, 0xE0D, 0xE1B, 0xE33, 0xE38, 0xE3A, 0xE48, 0xEB3, 0xEC8]
    var limits = [2, 6]
    for a in reps:
        for b in reps:
            for c in reps:
                var cps = [a, b, c]
                for mode in range(16):
                    for flags in range(4):
                        for limit in limits:
                            _test(Span(cps), mode, flags, limit)
    var empty = List[UInt32]()
    _test(Span(empty), 0, 0, 0)
    var lengths = [31, 32, 33, 132]
    var marks: List[UInt32] = [0xE48, 0xE3A, 0xE38]
    for length in lengths:
        var cps = List[UInt32](capacity=length)
        for i in range(length):
            cps.append(marks[i % len(marks)])
        _test(Span(cps), 15, 0, length)
