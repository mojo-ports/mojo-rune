# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks.rs
# (sync_invariants, soft-break part: the validity rule and the canonicalisation on sync).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.3 of the rich-text port. Deviations, recorded per the port rules:
# - Soft breaks are a sorted List[Int] of line indices (Rust Vec<u32> / SharedSlice<u32>).
#   Rust clamps stored values to u32; here they are Int, as in rich_document.mojo.
# - Rust works on the TextEdit fields in place (replace_if_changed). These are pure functions
#   that take the line count and the block store and return a new List[Int]. The caller
#   decides whether to replace the field (rich_document.mojo, part 46.1, owns the field and
#   keeps its own private copy of the same rule; this file is the shared, importable form).
# - Rust's sort_u32 + dedup + retain(valid) is _sorted_unique followed by a validity filter.
# - Not ported here: the splice shift of soft breaks during replace (Rust replace.rs, the
#   soft_breaks block) and amend.rs; those belong to the replace engine, not to this part.
"""Soft breaks (line indices that join into the previous line without a paragraph break).

A soft break at line `i` is valid when 0 < i < line_count and neither line `i` nor line `i-1`
is a Rule block. Valid soft breaks are kept sorted and unique.
"""

from rune_edit.blocks import BlockStore
from rune_edit.html_export import BlockKind


def soft_break_valid(idx: Int, line_count: Int, blocks: BlockStore) -> Bool:
    """Rust `valid` closure in sync_invariants: in range, and not touching a Rule line."""
    return (
        idx > 0
        and idx < line_count
        and blocks.get(idx).kind != BlockKind.Rule
        and blocks.get(idx - 1).kind != BlockKind.Rule
    )


def is_canonical_soft_breaks(lines: List[Int], line_count: Int, blocks: BlockStore) -> Bool:
    """True when `lines` is strictly ascending and every entry is valid (Rust `canonical`)."""
    for i in range(len(lines)):
        if not soft_break_valid(lines[i], line_count, blocks):
            return False
        if i > 0 and lines[i - 1] >= lines[i]:
            return False
    return True


def canonical_soft_breaks(lines: List[Int], line_count: Int, blocks: BlockStore) -> List[Int]:
    """Sort ascending, drop duplicates and invalid entries (Rust sort_u32, dedup, retain)."""
    var sorted_unique = List[Int]()
    for v in lines:
        var pos = len(sorted_unique)
        while pos > 0 and sorted_unique[pos - 1] > v:
            pos -= 1
        if pos > 0 and sorted_unique[pos - 1] == v:
            continue
        sorted_unique.insert(pos, v)
    var out = List[Int]()
    for v in sorted_unique:
        if soft_break_valid(v, line_count, blocks):
            out.append(v)
    return out^
