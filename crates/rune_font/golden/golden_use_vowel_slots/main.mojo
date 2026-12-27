from rune_font.use_vowel_slots import UseVowelGlyph, insert_use_vowel_circles


@fieldwise_init
struct Slot(UseVowelGlyph):
    var cp: UInt32
    var gid: UInt16
    var cluster: Int
    var mask: Int
    var allow_rtlm: Bool
    var feat_mask: Int
    var payload: Int

    def use_codepoint(self) -> UInt32:
        return self.cp

    def use_dotted_circle(self, gid: UInt16) -> Self:
        return Self(0x25CC, gid, self.cluster, self.mask, self.allow_rtlm, 0, 0)


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid) + ":" + String(slot.cluster)
            + ":" + String(slot.mask) + ":" + String(Int(slot.allow_rtlm))
            + ":" + String(slot.feat_mask) + ":" + String(slot.payload) + " "
        )
    return line + "|"


def _test(tag: String, chars: Span[UInt32, _], mapped: UInt16, limit: Int):
    var glyphs = List[Slot](capacity=len(chars))
    for i in range(len(chars)):
        glyphs.append(Slot(chars[i], UInt16(100 + i), 25 - i // 2, 1 << i, i % 2 != 0, 1001 + i, 200 + i))
    var scratch: List[Slot] = [Slot(0x78, 40, 80, 34, True, 50, 19)]
    var ok = 1
    try:
        insert_use_vowel_circles(tag, mapped, glyphs, scratch, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def main():
    var tags: List[String] = [
        "dev3", "bng3", "gur3", "gjr3", "ory3", "tml3", "tel3", "knd3",
        "mlm3", "brah", "khoj", "sind", "tirh", "modi", "takr", "deva",
    ]
    var leading: List[UInt32] = [
        0x0905, 0x0985, 0x0A05, 0x0A85, 0x0B05, 0x0B85, 0x0C12, 0x0C89,
        0x0D07, 0x11005, 0x11200, 0x112B0, 0x11481, 0x11600, 0x11680, 0x0905,
    ]
    var trailing: List[UInt32] = [
        0x0945, 0x09BE, 0x0A3E, 0x0ABE, 0x0B3E, 0x0BC2, 0x0C4C, 0x0CBE,
        0x0D57, 0x11038, 0x1122C, 0x112E0, 0x114B0, 0x11639, 0x116AD, 0x0945,
    ]
    var maps: List[UInt16] = [0, 0, 321]
    for script in range(len(tags)):
        var a = leading[script]
        var b = trailing[script]
        var reps: List[UInt32] = [a - 1, a, a + 1, b - 1, b, b + 1]
        for x in reps:
            for y in reps:
                var chars = [x, y, a, b, a]
                for mapped in maps:
                    for limit in range(8):
                        _test(tags[script], Span(chars), mapped, limit)
    var devanagari: List[UInt32] = [0x0930, 0x094D, 0x0907, 0x0905, 0x0945]
    for a in devanagari:
        for b in devanagari:
            for c in devanagari:
                var chars = [a, b, c, a, b, c]
                for mapped in maps:
                    for limit in range(3, 9):
                        _test("dev3", Span(chars), mapped, limit)
    var empty = List[UInt32]()
    _test("dev3", Span(empty), 321, 0)
    var single: List[UInt32] = [0x0905]
    _test("dev3", Span(single), 321, 0)
