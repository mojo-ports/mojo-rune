# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaped_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.shaped.mod import (
    L1Class, L1_ENTRY_X9_BIT, LogicalItem, ShapedCluster, ShapedParagraph, ShapedRare,
)
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BidiLevel


def _cluster(byte_len: UInt16, glyph_len: UInt8, ws: Whitespace) -> ShapedCluster:
    return ShapedCluster.new(
        0, byte_len, 1.5, 77, glyph_len, False, ws, True, True, False, True
    )


def test_shaped_cluster_packs_flags_and_round_trips_values() raises:
    var cluster = _cluster(12, 3, Whitespace.Tab)
    assert_equal(cluster.byte_start, 0)
    assert_equal(cluster.byte_len, 12)
    assert_equal(cluster.glyph_len(), 3)
    assert_true(cluster.whitespace() == Whitespace.Tab)
    assert_true(cluster.is_soft_wrap_before())
    assert_true(cluster.is_word_boundary())
    assert_true(cluster.is_grapheme_start())
    assert_true(not cluster.is_inline_glyph())


def test_paragraph_resolves_overflow_tables_and_l1_classes() raises:
    var para = ShapedParagraph(70000, BidiLevel(1), False)
    para.clusters.append(_cluster(0xFFFF, 0xFF, Whitespace.OtherSpaceSeparator))
    para.l1_resettable_clusters.append(L1_ENTRY_X9_BIT)
    var rare = ShapedRare()
    rare.large_cluster_byte_lens.append((UInt32(0), UInt32(70000)))
    rare.large_cluster_glyph_lens.append((UInt32(0), UInt32(300)))
    rare.logical_items.append(LogicalItem.TextRun(9))
    para.rare = Optional[ShapedRare](rare^)
    assert_equal(para.cluster_byte_len(0), 70000)
    assert_equal(para.cluster_glyph_len(0), 300)
    assert_true(para.l1_class(0) == L1Class.X9Transparent)
    assert_equal(para.logical_item_count(), 1)
    match para.logical_item(0):
        case LogicalItem.TextRun(idx):
            assert_equal(idx, 9)
        case _:
            assert_true(False, "expected TextRun")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
