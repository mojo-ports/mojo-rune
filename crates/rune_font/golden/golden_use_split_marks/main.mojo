from rune_font.use_split_marks import (
    UseSplitMarkCmap, UseSplitMarkGlyph, mapped_use_mark_split, split_use_marks,
)


@fieldwise_init
struct TestCmap(UseSplitMarkCmap):
    var mode: Int

    def map(self, cp: UInt32) -> UInt16:
        if (
            self.mode == 1 or self.mode == 2 and cp % 2 == 0
            or self.mode == 3 and cp % 2 != 0 or self.mode == 4 and cp != 0x093C
            or self.mode == 5 and cp != 0x0F72
        ):
            return UInt16(cp % 65535 + 1)
        return 0


@fieldwise_init
struct Slot(UseSplitMarkGlyph):
    var cp: UInt32
    var gid: UInt16
    var cluster: UInt32
    var mask: UInt32

    def use_codepoint(self) -> UInt32:
        return self.cp

    def with_use_character(self, cp: UInt32, gid: UInt16) -> Self:
        return Self(cp, gid, self.cluster, self.mask)


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid)
            + ":" + String(slot.cluster) + ":" + String(slot.mask) + " "
        )
    return line + "|"


def _test(cps: Span[UInt32, _], mode: Int, limit: Int):
    var glyphs = List[Slot](capacity=len(cps))
    for index in range(len(cps)):
        glyphs.append(Slot(cps[index], UInt16(301 + index), UInt32(50 - index), UInt32(1) << UInt32(index)))
    var scratch: List[Slot] = [Slot(0x78, 22, 23, 67)]
    var ok = 1
    try:
        split_use_marks(TestCmap(mode), glyphs, scratch, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    for cp in range(0x110000):
        if cp < 0xD800 or cp >= 0xE000:
            var mapped = mapped_use_mark_split(TestCmap(1), UInt32(cp))
            if mapped:
                var parts = mapped.value()
                print(cp, parts.first, parts.first_gid, parts.second, parts.second_gid)
    print(".")
    var reps: List[UInt32] = [0x61, 0x344, 0x958, 0x9CB, 0xB48, 0xD4C, 0xDDD, 0xF73, 0x1D160]
    var limits = [0, 3, 4, 6]
    for a in reps:
        for b in reps:
            for c in reps:
                var cps = [a, b, c]
                for mode in range(6):
                    for limit in limits:
                        _test(Span(cps), mode, limit)
    var empty = List[UInt32]()
    _test(Span(empty), 1, 0)
