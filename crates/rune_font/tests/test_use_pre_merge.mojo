from std.testing import assert_equal, TestSuite
from rune_font.use_pre_merge import UsePreMergeGlyph, merge_use_pre_segment_clusters


@fieldwise_init
struct Slot(UsePreMergeGlyph):
    var pre: Bool
    var cluster: UInt32

    def use_cluster(self) -> UInt32:
        return self.cluster

    def set_use_cluster(mut self, value: UInt32):
        self.cluster = value

    def is_use_pre(self) -> Bool:
        return self.pre


def test_cumulative_prebase_cluster_merge() raises:
    var slots: List[Slot] = [
        Slot(False, 8), Slot(False, 7), Slot(True, 9), Slot(False, 6),
        Slot(True, 5), Slot(False, 4), Slot(False, 3),
    ]
    merge_use_pre_segment_clusters[Slot](Span(slots), 0, 4)
    var got = List[UInt32]()
    for slot in slots:
        got.append(slot.cluster)
    assert_equal(got[0], UInt32(5))
    assert_equal(got[1], UInt32(5))
    assert_equal(got[2], UInt32(5))
    assert_equal(got[3], UInt32(5))
    assert_equal(got[4], UInt32(5))
    assert_equal(got[5], UInt32(4))
    assert_equal(got[6], UInt32(3))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
