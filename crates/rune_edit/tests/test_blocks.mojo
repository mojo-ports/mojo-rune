# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history_tests.rs
# (sparse_blocks_rule_navigation_and_unshared_history_eviction, rule part, and the
# splice_lines normalization check in marks_are_canonical_matches_normalize_marks_and_splice_normalizes_blocks).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The randomized dense-oracle test is Mojo-only: upstream has no store-level property test.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_edit.blocks import BlockStore, dense_blocks
from rune_edit.html_export import Block, BlockKind


def paragraph() -> Block:
    return Block(BlockKind.Paragraph, 0)


def rule() -> Block:
    return Block(BlockKind.Rule, 0)


def quote() -> Block:
    return Block(BlockKind.Quote, 0)


def store_from(blocks: List[Block]) -> BlockStore:
    var s = BlockStore()
    s.set_dense(blocks)
    return s^


def test_rule_navigation_across_leading_interior_contiguous_and_trailing_rules() raises:
    var blocks = List[Block]()
    blocks.append(rule())
    blocks.append(paragraph())
    blocks.append(rule())
    blocks.append(rule())
    blocks.append(quote())
    blocks.append(rule())
    var sparse = store_from(blocks)
    assert_equal(sparse.find_next_not(0, 6, rule()), 1)
    assert_equal(sparse.find_next_not(1, 6, rule()), 4)
    assert_equal(sparse.find_next_not(4, 6, rule()), -1)
    assert_equal(sparse.find_prev_not(1, rule()), -1)
    assert_equal(sparse.find_prev_not(4, rule()), 1)
    assert_equal(sparse.find_prev_not(6, rule()), 4)

    var all_rules = List[Block]()
    for _ in range(4):
        all_rules.append(rule())
    var all = store_from(all_rules)
    assert_equal(all.find_next_not(0, 4, rule()), -1)
    assert_equal(all.find_prev_not(4, rule()), -1)


def test_splice_normalizes_block_levels() raises:
    var sb = BlockStore()
    assert_true(sb.splice_lines(0, 0, Block(BlockKind.Bullet, 200), 2, Block(BlockKind.Heading, 99)))
    assert_true(sb.get(0) == Block(BlockKind.Bullet, 3))
    assert_true(sb.get(1) == Block(BlockKind.Heading, 6))
    assert_true(sb.get(2) == Block(BlockKind.Heading, 6))


def test_set_reports_change_and_get_past_end_is_paragraph() raises:
    var sb = BlockStore()
    assert_false(sb.set(3, paragraph()))
    assert_true(sb.set(3, quote()))
    assert_false(sb.set(3, quote()))
    assert_true(sb.get(3) == quote())
    assert_true(sb.get(4) == paragraph())
    assert_true(sb.get(-1) == paragraph())


def test_dense_round_trip_and_sync_demotes_non_empty_rules() raises:
    var blocks = List[Block]()
    blocks.append(rule())
    blocks.append(rule())
    blocks.append(quote())
    var text = String("\nx\n")
    var got = dense_blocks(text, blocks, None)
    assert_equal(len(got), 3)
    assert_true(got[0] == rule())
    assert_true(got[1] == paragraph())
    assert_true(got[2] == quote())


def test_sync_drops_disallowed_kinds_and_truncates() raises:
    var blocks = List[Block]()
    blocks.append(quote())
    blocks.append(Block(BlockKind.Bullet, 1))
    blocks.append(quote())
    var got = dense_blocks(String("a\nb"), blocks, Optional[Int](1 << 1))
    assert_equal(len(got), 2)
    assert_true(got[0] == paragraph())
    assert_true(got[1] == Block(BlockKind.Bullet, 1))


def lcg(mut state: Int) -> Int:
    state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
    return state >> 16


def random_block(mut state: Int) -> Block:
    var k = lcg(state) % 7
    var l = lcg(state) % 8
    if k == 0:
        return paragraph()
    if k == 1:
        return Block(BlockKind.Bullet, l)
    if k == 2:
        return Block(BlockKind.Numbered, l)
    if k == 3:
        return quote()
    if k == 4:
        return Block(BlockKind.Code, 0)
    if k == 5:
        return Block(BlockKind.Heading, l)
    return rule()


def same(a: List[Block], b: List[Block]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_random_ops_match_dense_oracle() raises:
    var state = 4242
    for _ in range(300):
        var oracle = List[Block](length=12, fill=paragraph())
        var store = BlockStore()
        for _ in range(40):
            var op = lcg(state) % 4
            var n = len(oracle)
            if op == 0:
                var first = lcg(state) % n
                var last = first + lcg(state) % (n - first)
                var b = random_block(state)
                _ = store.update_range(first, last, b)
                for i in range(first, last + 1):
                    oracle[i] = b
            elif op == 1:
                var a = lcg(state) % n
                var bb = a + lcg(state) % (n - a)
                var merged = random_block(state)
                var added = lcg(state) % 3
                var next_blk = random_block(state)
                _ = store.splice_lines(a, bb, merged, added, next_blk)
                var fresh = List[Block]()
                for i in range(a):
                    fresh.append(oracle[i])
                fresh.append(merged)
                for _ in range(added):
                    fresh.append(next_blk)
                for i in range(bb + 1, n):
                    fresh.append(oracle[i])
                oracle = fresh^
            elif op == 2:
                var dst = lcg(state) % n
                var count = lcg(state) % 4
                if dst + count > n:
                    count = n - dst
                var src_blocks = List[Block]()
                for _ in range(count + 2):
                    src_blocks.append(random_block(state))
                var src = store_from(src_blocks)
                _ = store.overlay_from(dst, src.runs, 1, 1 + count)
                for i in range(count):
                    oracle[dst + i] = src_blocks[1 + i]
            else:
                var b = random_block(state)
                var line = lcg(state) % n
                _ = store.set(line, b)
                oracle[line] = b
            assert_true(same(store.to_dense(len(oracle)), oracle))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
