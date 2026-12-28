# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/blocks.rs
# (SparseBlocks, BlockRun, push_run and the block-store operations) and
# crates/rune-edit/src/blocks/store.rs (BlockStore without the lazy dense cache).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.2 of the rich-text port. Deviations, recorded per the port rules:
# - Rust SharedSlice (Arc-shared, zero-copy clones) is a plain List of runs here. Sharing
#   and the pointer-equality fast paths (ptr_eq, data_ptr, bytes) are performance-only and
#   are not ported. replace_if_changed keeps the same "unchanged" result by comparing runs.
# - The lazy dense cache (OnceLock) is not ported; to_dense is computed on each call.
# - Option-returning finders return -1 for None.
# - update_range takes a constant replacement Block. Rust takes a closure; the only callers
#   in this part use a constant, so a closure is not needed yet.
# - Block is html_export.mojo's Block (BlockKind + level). Its constructor clamps list
#   levels to 0..=3 and heading levels to 1..=6, the same as Rust Block::normalize.
# - sync takes allowed kinds as Optional[Int] (None = all kinds allowed), matching
#   Option<u16> in Rust. kind_bit mirrors Block::kind_bit.
"""Sparse run-length block storage for paragraph blocks, one per LF-delimited line.

Plain lines (Paragraph) are never stored. Runs are sorted, disjoint, half-open line ranges
with distinct adjacent blocks, so every lookup is a binary search or a scan of the runs.
"""

from rune_edit.html_export import Block, BlockKind


@fieldwise_init
struct BlockRun(Copyable, ImplicitlyCopyable):
    """Half-open run `start..end` of consecutive lines sharing a non-Paragraph block."""

    var start: Int
    var end: Int
    var block: Block


def kind_bit(block: Block) -> Int:
    """Bit for the block kind in an allowed-kinds mask (Rust Block::kind_bit)."""
    if block.kind == BlockKind.Paragraph:
        return 1 << 0
    if block.kind == BlockKind.Bullet:
        return 1 << 1
    if block.kind == BlockKind.Numbered:
        return 1 << 2
    if block.kind == BlockKind.Quote:
        return 1 << 3
    if block.kind == BlockKind.Code:
        return 1 << 4
    if block.kind == BlockKind.Heading:
        return 1 << (5 + block.level - 1)
    return 1 << 11


def push_run(mut out: List[BlockRun], start: Int, end: Int, block: Block):
    """Append `start..end` as `block`, skipping empty ranges and Paragraph, merging with the last run."""
    if start >= end or block.kind == BlockKind.Paragraph:
        return
    var last = len(out) - 1
    if last >= 0 and out[last].end == start and out[last].block == block:
        out[last].end = end
    else:
        out.append(BlockRun(start, end, block))


def push_runs_before(mut out: List[BlockRun], runs: List[BlockRun], before: Int):
    """Append the parts of `runs` that lie before line `before`."""
    for r in runs:
        if r.start < before:
            push_run(out, r.start, min(r.end, before), r.block)


def _same_runs(a: List[BlockRun], b: List[BlockRun]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].start != b[i].start or a[i].end != b[i].end or a[i].block != b[i].block:
            return False
    return True


def _first_end_after(runs: List[BlockRun], line: Int) -> Int:
    """Index of the first run whose end is greater than `line` (partition point)."""
    var lo = 0
    var hi = len(runs)
    while lo < hi:
        var mid = (lo + hi) // 2
        if runs[mid].end <= line:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _non_empty_rule_lines(runs: List[BlockRun], text: String) -> List[Int]:
    """Ascending indices of non-empty LF-delimited lines covered by a Rule run."""
    var out = List[Int]()
    var bytes = text.as_bytes()
    var cursor = 0
    var line = 0
    var seg_start = 0
    for i in range(len(bytes) + 1):
        if i == len(bytes) or bytes[i] == 10:
            if i > seg_start:
                while cursor < len(runs) and runs[cursor].end <= line:
                    cursor += 1
                if cursor < len(runs) and runs[cursor].start <= line and runs[cursor].block.kind == BlockKind.Rule:
                    out.append(line)
            line += 1
            seg_start = i + 1
    return out^


struct BlockStore(Movable):
    var runs: List[BlockRun]

    def __init__(out self):
        self.runs = List[BlockRun]()

    def is_empty(self) -> Bool:
        return len(self.runs) == 0

    def clear(mut self):
        self.runs = List[BlockRun]()

    def get(self, line: Int) -> Block:
        """Block for 0-based `line`; Paragraph when unstyled or past the last run."""
        if line < 0:
            return Block()
        var idx = _first_end_after(self.runs, line)
        if idx < len(self.runs) and self.runs[idx].start <= line:
            return self.runs[idx].block
        return Block()

    def contains(self, block: Block) -> Bool:
        for r in self.runs:
            if r.block == block:
                return True
        return False

    def contains_kind(self, kind: BlockKind) -> Bool:
        """Whether any run has this kind (Rust `any` over runs)."""
        for r in self.runs:
            if r.block.kind == kind:
                return True
        return False

    def set_dense(mut self, blocks: List[Block]):
        """Build canonical runs from one block per line (Rust from_dense)."""
        var out = List[BlockRun]()
        for i in range(len(blocks)):
            push_run(out, i, i + 1, blocks[i])
        self.runs = out^

    def to_dense(self, line_count: Int) -> List[Block]:
        """Dense per-line blocks of length `line_count`."""
        var out = List[Block](length=line_count, fill=Block())
        for r in self.runs:
            var e = min(r.end, line_count)
            for i in range(r.start, e):
                out[i] = r.block
        return out^

    def find_next_not(self, after_line: Int, line_count: Int, excluded: Block) -> Int:
        """Smallest line in (after_line + 1)..line_count whose block differs from `excluded`; -1 if none."""
        var cur = after_line + 1
        var idx = _first_end_after(self.runs, cur)
        while cur < line_count:
            if idx < len(self.runs) and self.runs[idx].start <= cur and self.runs[idx].block == excluded:
                cur = self.runs[idx].end
                idx += 1
            else:
                return cur
        return -1

    def find_prev_not(self, before_line: Int, excluded: Block) -> Int:
        """Largest line in 0..before_line whose block differs from `excluded`; -1 if none."""
        if before_line == 0:
            return -1
        var cur = before_line - 1
        var idx = 0
        for i in range(len(self.runs)):
            if self.runs[i].start <= cur:
                idx = i + 1
        while idx > 0:
            var r = self.runs[idx - 1]
            if r.start > cur or cur >= r.end or r.block != excluded:
                break
            if r.start == 0:
                return -1
            cur = r.start - 1
            idx -= 1
        return cur

    def _replace_if_changed(mut self, var out: List[BlockRun]) -> Bool:
        if _same_runs(self.runs, out):
            return False
        self.runs = out^
        return True

    def set(mut self, line: Int, block: Block) -> Bool:
        if self.get(line) == block:
            return False
        return self.update_range(line, line, block)

    def update_range(mut self, first: Int, last: Int, block: Block) -> Bool:
        """Set every line in first..=last to `block`."""
        if first > last:
            return False
        var end = last + 1
        var out = List[BlockRun]()
        if len(self.runs) == 0:
            push_run(out, first, end, block)
            return self._replace_if_changed(out^)
        var cur = first
        for r in self.runs:
            var rs = r.start
            var re = r.end
            if re <= first:
                push_run(out, rs, re, r.block)
                continue
            if rs >= end:
                if cur < end:
                    push_run(out, cur, end, block)
                    cur = end
                push_run(out, rs, re, r.block)
                continue
            if rs < first:
                push_run(out, rs, first, r.block)
            var ov_s = max(rs, cur)
            if cur < ov_s:
                push_run(out, cur, ov_s, block)
            var ov_e = min(re, end)
            if ov_s < ov_e:
                push_run(out, ov_s, ov_e, block)
                cur = ov_e
            if re > end:
                push_run(out, end, re, r.block)
        if cur < end:
            push_run(out, cur, end, block)
        return self._replace_if_changed(out^)

    def splice_lines(
        mut self,
        line_a: Int,
        line_b: Int,
        merged: Block,
        added: Int,
        next_blk: Block,
    ) -> Bool:
        """Merge lines line_a..=line_b into `merged`, insert `added` copies of `next_blk` after line_a,
        and shift later runs by added - (line_b - line_a)."""
        var removed = line_b - line_a
        var plain_insert = merged.kind == BlockKind.Paragraph and (
            added == 0 or next_blk.kind == BlockKind.Paragraph
        )
        if len(self.runs) == 0 and plain_insert:
            return False
        if removed == 0 and added == 0:
            return self.set(line_a, merged)
        if plain_insert and len(self.runs) > 0 and self.runs[len(self.runs) - 1].end <= line_a:
            return False
        var out = List[BlockRun]()
        push_runs_before(out, self.runs, line_a)
        push_run(out, line_a, line_a + 1, merged)
        if added > 0:
            push_run(out, line_a + 1, line_a + 1 + added, next_blk)
        var tail = line_b + 1
        for r in self.runs:
            if r.end > tail:
                var s = max(r.start, tail) - removed + added
                var e = r.end - removed + added
                push_run(out, s, e, r.block)
        return self._replace_if_changed(out^)

    def overlay_from(
        mut self, dst_start: Int, src: List[BlockRun], src_start: Int, src_end: Int
    ) -> Bool:
        """Overwrite dst_start..dst_start + (src_end - src_start) with src[src_start..src_end]."""
        if src_start >= src_end:
            return False
        var dst_end = dst_start + (src_end - src_start)
        if len(self.runs) == 0 and len(src) == 0:
            return False
        var out = List[BlockRun]()
        push_runs_before(out, self.runs, dst_start)
        for r in src:
            var s = max(r.start, src_start) - src_start
            var e = max(0, min(r.end, src_end) - src_start)
            push_run(out, dst_start + s, dst_start + e, r.block)
        for r in self.runs:
            if r.end > dst_end:
                var s = max(r.start, dst_end)
                push_run(out, s, r.end, r.block)
        return self._replace_if_changed(out^)

    def sync(mut self, line_count: Int, allowed: Optional[Int], text: String) -> Bool:
        """Truncate past `line_count`, drop disallowed kinds, demote non-empty Rule lines to Paragraph."""
        if len(self.runs) == 0:
            return False
        var has_rule = False
        var all_ok = True
        for r in self.runs:
            if r.block.kind == BlockKind.Rule:
                has_rule = True
            if r.end > line_count:
                all_ok = False
            if allowed:
                if (allowed.value() & kind_bit(r.block)) == 0:
                    all_ok = False
        var bad = List[Int]()
        if has_rule:
            bad = _non_empty_rule_lines(self.runs, text)
        if all_ok and len(bad) == 0:
            return False
        var out = List[BlockRun]()
        var bi = 0
        for r in self.runs:
            var s = min(r.start, line_count)
            var e = min(r.end, line_count)
            if s >= e:
                continue
            var blk = r.block
            if allowed:
                if (allowed.value() & kind_bit(blk)) == 0:
                    blk = Block()
            if blk.kind == BlockKind.Rule:
                var cur = s
                while bi < len(bad) and bad[bi] < e:
                    var b = bad[bi]
                    bi += 1
                    if b >= s:
                        push_run(out, cur, b, blk)
                        cur = b + 1
                push_run(out, cur, e, blk)
            else:
                push_run(out, s, e, blk)
        return self._replace_if_changed(out^)


def count_lines(text: String) -> Int:
    """Number of LF-delimited lines in `text` (1 for empty text)."""
    var n = 1
    for b in text.as_bytes():
        if b == 10:
            n += 1
    return n


def dense_blocks(text: String, blocks: List[Block], allowed: Optional[Int]) -> List[Block]:
    """Per-line blocks a field holds after set_dense and sync, as TextEdit::blocks() reports them."""
    var store = BlockStore()
    store.set_dense(blocks)
    var lines = count_lines(text)
    _ = store.sync(lines, allowed, text)
    return store.to_dense(lines)
