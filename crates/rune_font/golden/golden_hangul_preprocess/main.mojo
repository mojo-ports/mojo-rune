from rune_font.hangul_preprocess import HangulCmap, HangulPreprocessGlyph, preprocess_hangul


@fieldwise_init
struct TestCmap(HangulCmap):
    var mode: Int

    def map(self, cp: UInt32) -> Optional[UInt16]:
        if self.mode == 7:
            return UInt16(0)
        if (
            self.mode == 1 or self.mode == 2 and 0x1100 <= cp <= 0x11FF
            or self.mode == 3 and 0xAC00 <= cp <= 0xD7A3
            or self.mode == 4 and cp != 0xAC00
            or self.mode == 5 and cp != 0xAC01
            or self.mode == 6 and cp != 0x11A8
        ):
            return UInt16(cp)
        return Optional[UInt16]()


@fieldwise_init
struct Slot(HangulPreprocessGlyph):
    var cp: UInt32
    var gid: UInt16
    var cluster: UInt32
    var mask: UInt32
    var source: Int

    def hangul_codepoint(self) -> UInt32:
        return self.cp

    def hangul_glyph_id(self) -> UInt16:
        return self.gid

    def hangul_cluster(self) -> UInt32:
        return self.cluster

    def with_hangul(self, cp: UInt32, gid: UInt16, cluster: UInt32, mask: UInt32) -> Self:
        return Self(cp, gid, cluster, self.mask | mask, self.source)


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid) + ":" + String(slot.cluster)
            + ":" + String(slot.mask) + ":" + String(slot.source) + " "
        )
    return line + "|"


def _test(cps: Span[UInt32, _], mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(cps))
    for index in range(len(cps)):
        var cluster = index if mode % 2 == 0 else len(cps) - index // 2
        glyphs.append(
            Slot(cps[index], UInt16(index + 100), UInt32(cluster), UInt32(1) << UInt32(index % 7), index)
        )
    var scratch: List[Slot] = [Slot(0x78, 555, 70, 62, 777)]
    var ok = 1
    try:
        preprocess_hangul(TestCmap(mode), glyphs, scratch, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    var reps: List[UInt32] = [
        0x61, 0x1100, 0xA960, 0x1160, 0x1161, 0xD7B0, 0x11A8, 0xD7CB,
        0xAC00, 0xAC01, 0xD7A3, 0x302E,
    ]
    var limits = [0, 2, 3, 9]
    for a in reps:
        for b in reps:
            for c in reps:
                var cps = [a, b, c]
                for mode in range(8):
                    for limit in limits:
                        _test(Span(cps), mode, limit)
    var empty = List[UInt32]()
    _test(Span(empty), 7, 0)
    var extended: List[UInt32] = [
        0x1100, 0xA960, 0x1161, 0xD7B0, 0x11A8, 0xD7CB, 0x302E,
        0xAC00, 0x11A8, 0x1100, 0x1161, 0x11A8,
    ]
    for mode in range(8):
        _test(Span(extended), mode, 40)
