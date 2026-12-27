from rune_font.sara_am import SaraAmCmap, SaraAmGlyph, decompose_sara_am


@fieldwise_init
struct TestCmap(SaraAmCmap):
    var mode: UInt32

    def map(self, cp: UInt32) -> UInt16:
        var index: UInt32
        match cp:
            case 0x0E4D:
                index = 0
            case 0x0E32:
                index = 1
            case 0x0ECD:
                index = 2
            case 0x0EB2:
                index = 3
            case _:
                return 0
        return UInt16(cp + 1) if self.mode & (UInt32(1) << index) else UInt16(0)


@fieldwise_init
struct Slot(SaraAmGlyph):
    var id: UInt16
    var cp: UInt32
    var cluster_id: UInt32
    var mask: UInt32

    def codepoint(self) -> UInt32:
        return self.cp

    def cluster(self) -> UInt32:
        return self.cluster_id

    def set_cluster(mut self, cluster: UInt32):
        self.cluster_id = cluster

    def with_character(self, cp: UInt32, gid: UInt16) -> Self:
        return Self(gid, cp, self.cluster_id, self.mask)


def _slots_text(slots: List[Slot]) -> String:
    var text = String()
    for slot in slots:
        text += (
            String(slot.cp) + ":" + String(slot.id) + ":"
            + String(slot.cluster_id) + ":" + String(slot.mask) + " "
        )
    return text + "|"


def _test(chars: Span[UInt32, _], mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for index in range(len(chars)):
        var cluster = index if mode % 2 == 0 else 7 - index // 2
        glyphs.append(
            Slot(UInt16(100 + index), chars[index], UInt32(cluster), UInt32(1) << UInt32(index))
        )
    var scratch: List[Slot] = [Slot(13, 0x78, 11, 139)]
    var success = 1
    try:
        decompose_sara_am(TestCmap(UInt32(mode)), glyphs, scratch, limit)
    except:
        success = 0
    print(String(success) + " " + _slots_text(glyphs) + _slots_text(scratch))


def main():
    var sources: List[UInt32] = [0x61, 0x0E01, 0x0E33, 0x0EB3, 0x0E48, 0x0EC8, 0x0E3B, 0x0E32]
    var limits = [3, 4, 8]
    for a in sources:
        for b in sources:
            for c in sources:
                for d in sources:
                    var chars = [a, b, c, d]
                    for mode in range(16):
                        for limit in limits:
                            _test(Span(chars), mode, limit)
    var empty = List[UInt32]()
    _test(Span(empty), 15, 0)
    var longer: List[UInt32] = [0x0E01, 0x0E48, 0x0E49, 0x0E4A, 0x0EC8, 0x0E33, 0x0EB3]
    _test(Span(longer), 15, 9)
