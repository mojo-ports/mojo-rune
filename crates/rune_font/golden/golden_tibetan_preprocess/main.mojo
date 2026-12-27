from rune_font.combining_class import tibetan_combining_class
from rune_font.tibetan_preprocess import TibetanPreprocessGlyph, preprocess_tibetan
from rune_font.tibetan_vowels import TibetanVowelCmap


@fieldwise_init
struct TestCmap(TibetanVowelCmap):
    var mode: Int

    def map(self, cp: UInt32) -> UInt16:
        var components: List[UInt32] = [0x0F71, 0x0F72, 0x0F74, 0x0F80, 0x0F81, 0x0FB2, 0x0FB3]
        for index in range(len(components)):
            if cp == components[index] and self.mode & (1 << index) != 0:
                return UInt16(cp + 1)
        return 0


@fieldwise_init
struct Slot(TibetanPreprocessGlyph):
    var gid: UInt16
    var cp: UInt32
    var cluster: UInt32
    var id: Int

    def mark_class(self) -> UInt8:
        return tibetan_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster

    def tibetan_codepoint(self) -> UInt32:
        return self.cp

    def with_tibetan_character(self, cp: UInt32, gid: UInt16) -> Self:
        return Self(gid, cp, self.cluster, self.id)


def _slot_text(slots: List[Slot]) -> String:
    var result = String()
    for slot in slots:
        result += (
            String(slot.cp) + ":" + String(slot.gid) + ":"
            + String(slot.cluster) + ":" + String(slot.id) + " "
        )
    return result + "|"


def _test(chars: Span[UInt32, _], mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for index in range(len(chars)):
        var cluster = index if mode % 2 == 0 else len(chars) - index // 2
        glyphs.append(Slot(UInt16(100 + index), chars[index], UInt32(cluster), index))
    var scratch: List[Slot] = [Slot(11, 0x78, 87, 9)]
    var success = 1
    try:
        preprocess_tibetan(TestCmap(mode), glyphs, scratch, limit)
    except:
        success = 0
    print(String(success) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    var sources: List[UInt32] = [
        0x61, 0x0F39, 0x0F71, 0x0F73, 0x0F74, 0x0F75, 0x0F76,
        0x0F77, 0x0F78, 0x0F79, 0x0F81, 0x0FB2, 0x0FC6,
    ]
    var modes = [0, 7, 15, 49, 113, 119, 126, 127]
    var limits = [2, 3, 9]
    for a in sources:
        for b in sources:
            for c in sources:
                var chars = [a, b, c]
                for mode in modes:
                    for limit in limits:
                        _test(Span(chars), mode, limit)
    var empty = List[UInt32]()
    _test(Span(empty), 127, 0)
    var lengths = [31, 32, 33, 250]
    var pattern: List[UInt32] = [0x0F74, 0x0FC6, 0x0F71, 0x0F39, 0x0F73]
    for length in lengths:
        var run = List[UInt32](capacity=length)
        for i in range(length):
            run.append(pattern[i % len(pattern)])
        _test(Span(run), 127, length * 3)
