from std.sys import argv
from rune_font.cmap import Cmap
from rune_font.otl import GlyphInfo
from rune_font.use_layout_preprocess import preprocess_use_layout_slots
from rune_font.use_preprocess import UsePreprocessGlyph, preprocess_use
from rune_font.use_split_marks import UseSplitMarkCmap
from rune_unicode.normalize import canonical_combining_class


@fieldwise_init
struct TestCmap(UseSplitMarkCmap, Copyable):
    var cmap: Cmap

    def map(self, cp: UInt32) -> UInt16:
        return self.cmap.map_codepoint(cp).or_else(0)


@fieldwise_init
struct Slot(UsePreprocessGlyph):
    var cp: UInt32
    var gid: UInt16
    var cluster: UInt32
    var mask: UInt32
    var allow_rtlm: Bool
    var feat_mask: UInt64
    var category: UInt8

    def use_codepoint(self) -> UInt32:
        return self.cp

    def use_dotted_circle(self, gid: UInt16) -> Self:
        return Self(0x25CC, gid, self.cluster, self.mask, self.allow_rtlm, 0, 0)

    def with_use_character(self, cp: UInt32, gid: UInt16) -> Self:
        return Self(cp, gid, self.cluster, self.mask, self.allow_rtlm, self.feat_mask, self.category)

    def mark_class(self) -> UInt8:
        return canonical_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster

    def use_mask(self) -> UInt32:
        return self.mask

    def set_use_mask(mut self, mask: UInt32):
        self.mask = mask

    def set_use_category(mut self, category: UInt8):
        self.category = category


def _slot_text(slots: List[Slot]) -> String:
    var line = String()
    for slot in slots:
        line += (
            String(slot.cp) + ":" + String(slot.gid) + ":" + String(slot.cluster)
            + ":" + String(slot.mask) + ":" + String(Int(slot.allow_rtlm))
            + ":" + String(slot.feat_mask) + ":" + String(slot.category) + " "
        )
    return line + "|"


def _test(tag: String, cmap: TestCmap, cps: Span[UInt32, _], reverse: Bool, limit: Int):
    var glyphs = List[Slot](capacity=len(cps))
    for i in range(len(cps)):
        var cluster = len(cps) - i // 2 if reverse else i
        var mask = UInt32(0x8000F000) | (UInt32(1) << UInt32(i % 7))
        glyphs.append(Slot(cps[i], UInt16(500 + i), UInt32(cluster), mask, i % 2 != 0, UInt64(900 + i), 97))
    var scratch: List[Slot] = [Slot(0x78, 111, 444, 0x127, True, 92, 19)]
    var pre: List[UInt32] = [0x1820, 0x1828] if reverse else [0x0628, 0x064E]
    var post: List[UInt32] = [0x180B, 0x1820] if reverse else [0xE0100, 0x0627]
    var ok = 1
    try:
        preprocess_use(tag, cmap, Span(pre), Span(post), glyphs, scratch, limit)
    except:
        ok = 0
    print(String(ok) + " " + _slot_text(glyphs) + _slot_text(scratch))


def _test_boundary_context(
    tag: String,
    cmap: TestCmap,
    pre: List[UInt32],
    cps: Span[UInt32, _],
    post: List[UInt32],
):
    var glyphs = List[GlyphInfo](capacity=len(cps))
    for i in range(len(cps)):
        var slot = GlyphInfo(UInt16(500 + i), UInt32(i))
        slot.codepoint = cps[i]
        slot.mask = UInt32(0x8000F000) | (UInt32(1) << UInt32(i % 7))
        slot.feat_mask = UInt64(900 + i)
        glyphs.append(slot)
    try:
        preprocess_use_layout_slots(
            tag, cmap.cmap, glyphs, 16, pre.copy(), post.copy(),
        )
        var line = "1 "
        for slot in glyphs:
            line += (
                String(slot.codepoint) + ":" + String(slot.gid) + ":" + String(slot.cluster)
                + ":" + String(slot.mask) + ":" + String(Int(slot.allow_rtlm))
                + ":" + String(slot.feat_mask) + ":" + String(slot.indic_cat) + " "
            )
        print(line + "||")
    except:
        print("0 ||")


def main() raises:
    var dir = String(argv()[1])
    var maps = List[TestCmap]()
    for mode in range(5):
        var data = open(dir + "/" + String(mode) + ".bin", "r").read_bytes()
        maps.append(TestCmap(Cmap(data^)))
    var tags: List[String] = ["dev3", "mong", "adlm", "tibt", "bng3"]
    var reps: List[UInt32] = [0x61, 0x0905, 0x0945, 0x0344, 0x0F73, 0x0628, 0x1820, 0x180B, 0x180F, 0x200D]
    var limits = [2, 3, 8]
    for tag in tags:
        for a in reps:
            for b in reps:
                for c in reps:
                    var cps = [a, b, c]
                    for mode in range(len(maps)):
                        for limit in limits:
                            _test(tag, maps[mode], Span(cps), mode % 2 == 1, limit)
    var deva: List[UInt32] = [0x0930, 0x094D, 0x0907, 0x0F73]
    _test("dev3", maps[3], Span(deva), True, 4)
    var bengali: List[UInt32] = [0x0985, 0x09BE, 0x09CB]
    _test("bng3", maps[3], Span(bengali), True, 9)
    var empty = List[UInt32]()
    _test("mong", maps[3], Span(empty), True, 0)
    var adlm_pre = List[UInt32]()
    adlm_pre.append(0x0628)
    var one_beh = [UInt32(0x0628)]
    var alef_post = List[UInt32]()
    alef_post.append(0x0627)
    var no_context = List[UInt32]()
    _test_boundary_context("adlm", maps[3], adlm_pre, Span(one_beh), no_context)
    _test_boundary_context("adlm", maps[3], no_context, Span(one_beh), alef_post)
    _test_boundary_context("mong", maps[3], adlm_pre, Span(one_beh), alef_post)
