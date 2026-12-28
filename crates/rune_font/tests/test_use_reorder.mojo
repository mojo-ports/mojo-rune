from std.testing import assert_equal, TestSuite
from rune_font.use_reorder import UseReorderGlyph, reorder_use_syllables


@fieldwise_init
struct Slot(UseReorderGlyph):
    var id: Int
    var cluster: UInt32
    var category: UInt8
    var lig_id: UInt16
    var lig_comp: UInt8
    var kind: UInt8

    def use_cluster(self) -> UInt32:
        return self.cluster

    def set_use_cluster(mut self, value: UInt32):
        self.cluster = value

    def is_use_pre(self) -> Bool:
        return (self.category == 22 or self.category == 23) and self.lig_comp == 0

    def use_syllable_tag(self) -> UInt8:
        return self.kind

    def use_syllable_kind(self) -> UInt8:
        return self.kind

    def use_category(self) -> UInt8:
        return self.category

    def use_lig_id(self) -> UInt16:
        return self.lig_id

    def use_lig_comp(self) -> UInt8:
        return self.lig_comp

    def set_use_category(mut self, category: UInt8):
        self.category = category


def test_small_prebase_reordering_and_cluster_merge() raises:
    var slots: List[Slot] = [
        Slot(0, 10, 1, 0, 0, 3), Slot(1, 7, 22, 0, 0, 3),
        Slot(2, 8, 23, 0, 0, 3), Slot(3, 9, 1, 0, 0, 3),
    ]
    var scratch = List[Slot]()
    reorder_use_syllables[Slot](Span(slots), scratch)
    assert_equal(slots[0].id, 2)
    assert_equal(slots[1].id, 1)
    assert_equal(slots[2].id, 0)
    assert_equal(slots[0].cluster, UInt32(7))
    assert_equal(slots[1].cluster, UInt32(7))
    assert_equal(slots[2].cluster, UInt32(7))


def test_large_prebase_reordering_uses_cumulative_merge() raises:
    var slots = List[Slot](capacity=33)
    for i in range(33):
        slots.append(Slot(i, UInt32(40 - i), 1, 0, 0, 3))
    slots[32].category = 22
    var scratch = List[Slot]()
    reorder_use_syllables[Slot](Span(slots), scratch)
    assert_equal(slots[0].id, 32)
    assert_equal(slots[0].cluster, UInt32(8))
    assert_equal(slots[1].id, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
