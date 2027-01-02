# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text-run navigation (`InnerPosition`, `TextPosition`) over `Role.TextRun` descendants (part 84.6).

`WeakPosition` is `rune_a11y.roles.TextPosition`. `TextRange`, `WeakRange` are in text/range.mojo and
the `NodeRef` text entry points in text/node.mojo.

Deviations:
- Rust iterators (`following_text_runs`, `preceding_text_runs`, `text_runs`) are lists, see
  text/node.mojo. Loops over them read the list once, so a tree change during a loop is not seen.
- `TreeView` (Live or Delta) is not ported: positions hold the live `NodeRef`, whose tree pointer is
  the `TreeView`. `InnerPosition.upgrade` takes that pointer.
- `PartialOrd` on `TextPosition` is `partial_cmp(other) -> Optional[Int]` (-1, 0, 1 or None when the
  roots differ). `PartialEq` is `__eq__`.
- The `#[cfg(test)]` re-exports (`DEFAULT_PAGE_LINES`) are in text/node.mojo.
"""
from std.collections import Optional

from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import (
    character_lengths as node_character_lengths,
    next_on_line as node_next_on_line,
    previous_on_line as node_previous_on_line,
    value as node_value,
    word_starts as node_word_starts,
)
from rune_a11y.roles import Role, TextPosition as WeakPosition
from rune_a11y.text.node import (
    PASSWORD_MASKING_CHARACTER,
    _slice_or_empty,
    document_end,
    document_start,
    following_text_runs,
    is_password_input,
    page_lines_from_bounds,
    positive_finite_height,
    preceding_text_runs,
    relative_index_path,
    run_character_len,
    text_attributes_differ,
    text_node_filter,
    text_runs,
    text_runs_need_masking,
    tree_node_cap,
    usv_count_of,
    utf16_count_of,
)
from rune_a11y.filter import FilterResult
from rune_a11y.text.range import TextRange, compare_comparable
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree
from rune_text_types.tt_segmenter import is_word_segment


def _tree_node(tree: Pointer[A11yTree, MutUntrackedOrigin], id: NodeId) -> Optional[NodeRef]:
    return node_by_id(tree[], id)


def is_text_run_in_root(node: NodeRef, root_id: NodeId) -> Bool:
    if node.role() != Role.TextRun or node.id() == root_id:
        return False
    var cur = node
    for _ in range(tree_node_cap(node)):
        var parent = cur.parent_ref()
        if not parent:
            return False
        var p = parent.value()
        if p.id() == root_id:
            return True
        if text_node_filter(root_id, p) != FilterResult.ExcludeNode:
            return False
        cur = p
    return False


def is_empty_document_anchor(node: NodeRef, root_id: NodeId) -> Bool:
    return (
        node.id() == root_id
        and (node.role() == Role.Document or node.role() == Role.RootWebArea)
        and len(text_runs(node)) == 0
    )


def _opt_id_ne(a: Optional[NodeId], b: Optional[NodeId]) -> Bool:
    if a and b:
        return a.value() != b.value()
    return Bool(a) != Bool(b)


@fieldwise_init
struct InnerPosition(Copyable, ImplicitlyCopyable, Movable):
    var node: NodeRef
    var character_index: Int

    @staticmethod
    def upgrade(
        tree: Pointer[A11yTree, MutUntrackedOrigin], root_id: NodeId, weak: WeakPosition
    ) -> Optional[InnerPosition]:
        var node_o = _tree_node(tree, weak.node)
        if not node_o:
            return None
        var node = node_o.value()
        if is_empty_document_anchor(node, root_id):
            if weak.character_index == 0:
                return Optional[InnerPosition](InnerPosition(node, 0))
            return None
        if not is_text_run_in_root(node, root_id):
            return None
        if weak.character_index > len(node_character_lengths(node._node())):
            return None
        return Optional[InnerPosition](InnerPosition(node, weak.character_index))

    @staticmethod
    def clamped_upgrade(
        tree: Pointer[A11yTree, MutUntrackedOrigin], root_id: NodeId, weak: WeakPosition
    ) -> Optional[InnerPosition]:
        var node_o = _tree_node(tree, weak.node)
        if not node_o:
            return None
        var node = node_o.value()
        if is_empty_document_anchor(node, root_id):
            if weak.character_index == 0:
                return Optional[InnerPosition](InnerPosition(node, 0))
            return None
        if not is_text_run_in_root(node, root_id):
            return None
        var n = len(node_character_lengths(node._node()))
        return Optional[InnerPosition](InnerPosition(node, min(weak.character_index, n)))

    def is_run_start(self) -> Bool:
        return self.character_index == 0

    def is_line_start(self) -> Bool:
        return self.is_run_start() and (
            self.node.role() != Role.TextRun or not node_previous_on_line(self.node._node())
        )

    def is_run_end(self) -> Bool:
        return self.character_index == run_character_len(self.node)

    def is_line_end(self) -> Bool:
        return self.is_run_end() and (self.node.role() != Role.TextRun or not node_next_on_line(self.node._node()))

    def is_paragraph_end(self) -> Bool:
        if self.node.role() != Role.TextRun or not self.is_line_end():
            return False
        var v = node_value(self.node._node())
        return Bool(v) and v.value().endswith("\n")

    def is_document_start(self, root_node: NodeRef) -> Bool:
        if not self.is_run_start():
            return False
        for n in preceding_text_runs(self.node, root_node):
            if len(node_character_lengths(n._node())) != 0:
                return False
        return True

    def is_document_end(self, root_node: NodeRef) -> Bool:
        if not self.is_run_end():
            return False
        for n in following_text_runs(self.node, root_node):
            if len(node_character_lengths(n._node())) != 0:
                return False
        return True

    def biased_to_start(self, root_node: NodeRef) -> InnerPosition:
        var pos = self
        if not pos.is_run_end():
            return pos
        for node in following_text_runs(self.node, root_node):
            pos = InnerPosition(node, 0)
            if not pos.is_run_end():
                break
        return pos

    def biased_to_end(self, root_node: NodeRef) -> InnerPosition:
        var pos = self
        if not pos.is_run_start():
            return pos
        for node in preceding_text_runs(self.node, root_node):
            var ln = len(node_character_lengths(node._node()))
            pos = InnerPosition(node, ln)
            if ln != 0:
                break
        return pos

    def comparable(self, root_node: NodeRef) -> Tuple[List[Int], Int]:
        var norm = self.biased_to_start(root_node)
        return (relative_index_path(norm.node, root_node.id()), norm.character_index)

    def line_start(self, root_node: NodeRef) -> InnerPosition:
        var root_id = root_node.id()
        if self.node.id() == root_id:
            return InnerPosition(self.node, 0)
        var node = self.node
        for _ in range(tree_node_cap(node)):
            var id = node_previous_on_line(node._node())
            if not id:
                break
            var prev = _tree_node(node.tree, id.value())
            if not prev:
                break
            var p = prev.value()
            if p.id() == node.id() or not is_text_run_in_root(p, root_id):
                break
            node = p
        return InnerPosition(node, 0)

    def line_end(self, root_node: NodeRef) -> InnerPosition:
        var root_id = root_node.id()
        if self.node.id() == root_id:
            return InnerPosition(self.node, 0)
        var node = self.node
        for _ in range(tree_node_cap(node)):
            var id = node_next_on_line(node._node())
            if not id:
                break
            var nxt = _tree_node(node.tree, id.value())
            if not nxt:
                break
            var p = nxt.value()
            if p.id() == node.id() or not is_text_run_in_root(p, root_id):
                break
            node = p
        return InnerPosition(node, len(node_character_lengths(node._node())))

    def downgrade(self) -> WeakPosition:
        return WeakPosition(self.node.id(), self.character_index)

    def __eq__(self, other: InnerPosition) -> Bool:
        return self.node.id() == other.node.id() and self.character_index == other.character_index


def _min_start_after(starts: List[UInt8], lo_exclusive: Int, hi_exclusive: Int) -> Optional[Int]:
    """Smallest `s` in `starts` with `lo_exclusive < s < hi_exclusive`."""
    var best = Optional[Int]()
    for b in starts:
        var s = Int(b)
        if s > lo_exclusive and s < hi_exclusive:
            if not best or s < best.value():
                best = Optional[Int](s)
    return best


def _max_start_before(starts: List[UInt8], hi_exclusive_a: Int, hi_exclusive_b: Int) -> Optional[Int]:
    var best = Optional[Int]()
    for b in starts:
        var s = Int(b)
        if s < hi_exclusive_a and s < hi_exclusive_b:
            if not best or s > best.value():
                best = Optional[Int](s)
    return best


struct TextPosition(Copyable, ImplicitlyCopyable, Movable):
    """A resolved position inside a text container backed by `Role.TextRun` children."""

    var root_node: NodeRef
    var inner: InnerPosition

    def __init__(out self, root_node: NodeRef, inner: InnerPosition):
        self.root_node = root_node
        self.inner = inner

    def to_raw(self) -> WeakPosition:
        return self.inner.downgrade()

    def inner_node(self) -> NodeRef:
        return self.inner.node

    def at(self, node: NodeRef, character_index: Int) -> TextPosition:
        return TextPosition(self.root_node, InnerPosition(node, character_index))

    def word_starts(self, node: NodeRef) -> List[UInt8]:
        if is_password_input(self.root_node):
            return List[UInt8]()
        return node_word_starts(node._node())

    def run_starts_with_word(self, node: NodeRef) -> Bool:
        if is_password_input(self.root_node):
            return True
        var n = node._node()
        var lengths = node_character_lengths(n)
        if len(lengths) == 0:
            return False
        var vo = node_value(n)
        if not vo:
            return True
        var v = vo.value()
        var first_len = Int(lengths[0])
        var bytes = v.as_bytes()
        if first_len > 0 and len(bytes) > 0:
            var b = Int(bytes[0])
            if b < 0x80 and not (b == 32 or b == 9 or b == 10 or b == 13 or b == 0x0B or b == 0x0C):
                return True
        var end_char = _min_start_after(self.word_starts(node), 0, len(lengths))
        var ec = end_char.value() if end_char else min(len(lengths), 256)
        var end_byte = 0
        for k in range(ec):
            end_byte += Int(lengths[k])
        if end_byte > len(bytes):
            return False
        if end_byte < len(bytes) and (Int(bytes[end_byte]) & 0xC0) == 0x80:
            return False
        return is_word_segment(String(v[byte=0:end_byte]))

    def is_word_paragraph_start(self) -> Bool:
        var starts_block = self.is_paragraph_start()
        if not starts_block and self.is_line_start():
            var rr = self.root_node.role()
            if rr == Role.Document or rr == Role.RootWebArea:
                var e = self.inner.biased_to_end(self.root_node)
                starts_block = _opt_id_ne(e.node.parent_id(), self.inner.node.parent_id())
        return starts_block and self.run_starts_with_word(self.inner.node)

    def is_format_start(self) -> Bool:
        if self.is_document_start():
            return True
        if self.inner.character_index != 0:
            return False
        for n in preceding_text_runs(self.inner.node, self.root_node):
            if run_character_len(n) > 0:
                return text_attributes_differ(self.inner.node, n)
        return False

    def is_word_start(self) -> Bool:
        if self.is_word_paragraph_start():
            return True
        var ln = run_character_len(self.inner.node)
        if self.inner.character_index < ln and self.inner.character_index < 256:
            for b in self.word_starts(self.inner.node):
                if Int(b) == self.inner.character_index:
                    return True
        return False

    def is_line_start(self) -> Bool:
        return self.inner.is_line_start()

    def is_line_end(self) -> Bool:
        return self.inner.is_line_end()

    def is_paragraph_start(self) -> Bool:
        return self.is_document_start() or (
            self.is_line_start() and self.inner.biased_to_end(self.root_node).is_paragraph_end()
        )

    def is_paragraph_end(self) -> Bool:
        return self.is_document_end() or self.inner.is_paragraph_end()

    def is_paragraph_separator(self) -> Bool:
        if self.is_document_end():
            return False
        var nxt = self.forward_to_character_end()
        return (not nxt.is_document_end()) and nxt.is_paragraph_end()

    def is_page_start(self) -> Bool:
        if self.is_document_start():
            return True
        return self.is_line_start() and not self.is_document_end() and self.line_index() % self.page_lines() == 0

    def is_document_start(self) -> Bool:
        return self.inner.is_document_start(self.root_node)

    def is_document_end(self) -> Bool:
        return self.inner.is_document_end(self.root_node)

    def to_degenerate_range(self) -> TextRange:
        return TextRange.new(self.root_node, self.inner, self.inner)

    def to_global_usv_index(self) -> Int:
        var is_masked = text_runs_need_masking(self.root_node)
        var total = 0
        for node in text_runs(self.root_node):
            var n = node._node()
            var lengths = node_character_lengths(n)
            if is_masked:
                if node.id() == self.inner.node.id():
                    return total + min(self.inner.character_index, len(lengths))
                total += len(lengths)
                continue
            var vo = node_value(n)
            var text = vo.value() if vo else String("")
            if node.id() == self.inner.node.id():
                var end = min(self.inner.character_index, len(lengths))
                var byte_end = 0
                for k in range(end):
                    byte_end += Int(lengths[k])
                return total + usv_count_of(_slice_or_empty(text, 0, byte_end))
            total += usv_count_of(text)
        return total

    def to_global_utf16_index(self) -> Int:
        var is_masked = text_runs_need_masking(self.root_node)
        var total = 0
        for node in text_runs(self.root_node):
            var n = node._node()
            var lengths = node_character_lengths(n)
            if is_masked:
                if node.id() == self.inner.node.id():
                    return total + min(self.inner.character_index, len(lengths))
                total += len(lengths)
                continue
            var vo = node_value(n)
            var text = vo.value() if vo else String("")
            if node.id() == self.inner.node.id():
                var end = min(self.inner.character_index, len(lengths))
                var byte_end = 0
                for k in range(end):
                    byte_end += Int(lengths[k])
                return total + utf16_count_of(_slice_or_empty(text, 0, byte_end))
            total += utf16_count_of(text)
        return total

    def to_line_index(self) -> Int:
        var pos = self.copy()
        if not pos.is_line_start():
            pos = pos.backward_to_line_start()
        var lines = 0
        for _ in range(tree_node_cap(self.root_node)):
            if pos.is_document_start():
                break
            var nxt = pos.backward_to_line_start()
            if nxt == pos:
                break
            pos = nxt^
            lines += 1
        return lines

    def biased_to_start(self) -> TextPosition:
        return TextPosition(self.root_node, self.inner.biased_to_start(self.root_node))

    def biased_to_end(self) -> TextPosition:
        return TextPosition(self.root_node, self.inner.biased_to_end(self.root_node))

    def forward_to_character_start(self) -> TextPosition:
        var pos = self.inner.biased_to_start(self.root_node)
        var mx = run_character_len(pos.node)
        return TextPosition(
            self.root_node,
            InnerPosition(pos.node, min(pos.character_index + 1, mx)).biased_to_start(self.root_node),
        )

    def forward_to_character_end(self) -> TextPosition:
        var pos = self.inner.biased_to_start(self.root_node)
        var mx = run_character_len(pos.node)
        return TextPosition(self.root_node, InnerPosition(pos.node, min(pos.character_index + 1, mx)))

    def backward_to_character_start(self) -> TextPosition:
        var pos = self.inner.biased_to_end(self.root_node)
        var idx = pos.character_index - 1 if pos.character_index > 0 else 0
        return TextPosition(self.root_node, InnerPosition(pos.node, idx).biased_to_start(self.root_node))

    def forward_to_format_start(self) raises -> TextPosition:
        var start = self.biased_to_start()
        if start.is_document_end():
            return start^
        for node in following_text_runs(start.inner.node, self.root_node):
            if run_character_len(node) > 0 and text_attributes_differ(start.inner.node, node):
                return TextPosition(self.root_node, InnerPosition(node, 0))
        return self.document_end()

    def forward_to_format_end(self) raises -> TextPosition:
        return self.forward_to_format_start().biased_to_end()

    def backward_to_format_start(self) raises -> TextPosition:
        if self.inner.character_index != 0:
            var candidate = self.at(self.inner.node, 0)
            if candidate.is_format_start():
                return candidate^
        for node in preceding_text_runs(self.inner.node, self.root_node):
            if run_character_len(node) == 0:
                continue
            var candidate = self.at(node, 0)
            if candidate.is_format_start():
                return candidate^
        return self.document_start()

    def forward_to_word_start(self) raises -> TextPosition:
        var pos = self.inner.biased_to_start(self.root_node)
        var ln = run_character_len(pos.node)
        var found = _min_start_after(self.word_starts(pos.node), pos.character_index, ln)
        if found:
            return self.at(pos.node, found.value())
        for node in following_text_runs(pos.node, self.root_node):
            var start_pos = self.at(node, 0)
            if start_pos.is_word_paragraph_start():
                return start_pos^
            var l2 = len(node_character_lengths(node._node()))
            var s = _min_start_after(self.word_starts(node), -1, l2)
            if s:
                return self.at(node, s.value())
        return self.document_end()

    def forward_to_word_end(self) raises -> TextPosition:
        return self.forward_to_word_start().biased_to_end()

    def backward_to_word_start(self) raises -> TextPosition:
        var ln = run_character_len(self.inner.node)
        var found = _max_start_before(self.word_starts(self.inner.node), self.inner.character_index, ln)
        if found:
            return self.at(self.inner.node, found.value())
        if self.inner.character_index != 0:
            var candidate = self.at(self.inner.node, 0)
            if candidate.is_word_paragraph_start():
                return candidate^
        for node in preceding_text_runs(self.inner.node, self.root_node):
            var l2 = len(node_character_lengths(node._node()))
            var s = _max_start_before(self.word_starts(node), l2, l2)
            if s:
                return self.at(node, s.value())
            var candidate = self.at(node, 0)
            if candidate.is_word_paragraph_start():
                return candidate^
        return self.document_start()

    def forward_to_line_start(self) -> TextPosition:
        return TextPosition(
            self.root_node, self.inner.line_end(self.root_node).biased_to_start(self.root_node)
        )

    def forward_to_line_end(self) -> TextPosition:
        var pos = self.inner.biased_to_start(self.root_node)
        return TextPosition(self.root_node, pos.line_end(self.root_node))

    def backward_to_line_start(self) -> TextPosition:
        var pos = self.inner.biased_to_end(self.root_node)
        return TextPosition(
            self.root_node, pos.line_start(self.root_node).biased_to_start(self.root_node)
        )

    def forward_to_paragraph_start(self) -> TextPosition:
        var cur = self.copy()
        for _ in range(tree_node_cap(self.root_node)):
            var nxt = cur.forward_to_line_start()
            if nxt == cur:
                break
            cur = nxt^
            if cur.is_document_end() or cur.inner.biased_to_end(self.root_node).is_paragraph_end():
                break
        return cur^

    def forward_to_paragraph_end(self) -> TextPosition:
        var cur = self.copy()
        for _ in range(tree_node_cap(self.root_node)):
            var nxt = cur.forward_to_line_end()
            if nxt == cur:
                break
            cur = nxt^
            if cur.is_document_end() or cur.inner.is_paragraph_end():
                break
        return cur^

    def backward_to_paragraph_start(self) -> TextPosition:
        var cur = self.copy()
        for _ in range(tree_node_cap(self.root_node)):
            var nxt = cur.backward_to_line_start()
            if nxt == cur:
                break
            cur = nxt^
            if cur.is_paragraph_start():
                break
        return cur^

    def line_index(self) -> Int:
        var cur = self.copy() if self.is_line_start() else self.backward_to_line_start()
        var idx = 0
        for _ in range(tree_node_cap(self.root_node)):
            if cur.is_document_start():
                break
            var prev = cur.backward_to_line_start()
            if prev == cur:
                break
            cur = prev^
            idx += 1
        return idx

    def page_lines(self) -> Int:
        var runs = text_runs(self.root_node)
        var lh = Optional[Float64]()
        for r in runs:
            if run_character_len(r) > 0:
                var h = positive_finite_height(r)
                if h:
                    lh = h
                    break
        if not lh:
            for r in runs:
                var h = positive_finite_height(r)
                if h:
                    lh = h
                    break
        return page_lines_from_bounds(self.root_node, lh)

    def forward_to_page_start(self) -> TextPosition:
        var start = self.biased_to_start()
        if start.is_document_end():
            return start^
        var page = start.page_lines()
        var line_start = start.copy() if start.is_line_start() else start.backward_to_line_start()
        var steps = min(page - (line_start.line_index() % page), tree_node_cap(self.root_node))
        var cur = line_start^
        for _ in range(steps):
            var nxt = cur.forward_to_line_start()
            if nxt == cur:
                break
            cur = nxt^
            if cur.is_document_end():
                break
        return cur^

    def forward_to_page_end(self) raises -> TextPosition:
        return self.forward_to_page_start().biased_to_end()

    def backward_to_page_start(self) -> TextPosition:
        if self.is_document_start():
            return self.copy()
        var page = self.page_lines()
        var line_start = self.copy() if self.is_line_start() else self.backward_to_line_start()
        var rem = line_start.line_index() % page
        var steps = page if (self.is_line_start() and rem == 0) else rem
        steps = min(steps, tree_node_cap(self.root_node))
        var cur = line_start^
        for _ in range(steps):
            if cur.is_document_start():
                break
            var prev = cur.backward_to_line_start()
            if prev == cur:
                break
            cur = prev^
        return cur^

    def document_start(self) raises -> TextPosition:
        return document_start(self.root_node)

    def document_end(self) raises -> TextPosition:
        return document_end(self.root_node)

    def __eq__(self, other: TextPosition) -> Bool:
        return self.root_node.id() == other.root_node.id() and self.inner == other.inner

    def __ne__(self, other: TextPosition) -> Bool:
        return not (self == other)

    def partial_cmp(self, other: TextPosition) -> Optional[Int]:
        if self.root_node.id() != other.root_node.id():
            return None
        return Optional[Int](
            compare_comparable(self.inner.comparable(self.root_node), other.inner.comparable(self.root_node))
        )
