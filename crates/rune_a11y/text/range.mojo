# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text/range.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ordered text ranges over `Role.TextRun` descendants and their weak handles (part 84.8).

Deviations:
- `walk` with a callback becomes `walk_nodes`, the list of nodes the Rust walk visits in order
  (start node, then the following runs up to and including the end node).
- `traverse_text` / `write_text` are not ported; `text()` builds the string directly.
- `TextRangePropertyValue`, `fetch_property` and the per-property range getters are not ported
  (no upstream test in this part uses them).
- `WeakRange.reanchor_document` is Windows only and is not ported.
- `comparable()` is `(List[Int], Int)`, compared lexicographically by `compare_comparable`.
"""
from std.collections import Optional
from std.math import isfinite

from rune_a11y.geometry import Rect
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import (
    bounds as node_bounds,
    character_lengths as node_character_lengths,
    value as node_value,
)
from rune_a11y.roles import Role, TextDirection, TextPosition as WeakPosition, TextSelection
from rune_a11y.text.mod import InnerPosition, TextPosition
from rune_a11y.text.node import (
    CharacterMetrics,
    PASSWORD_MASKING_CHARACTER,
    _slice_or_empty,
    following_text_runs,
    supports_text_ranges,
    text_direction,
    text_runs_need_masking,
)
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def compare_comparable(a: Tuple[List[Int], Int], b: Tuple[List[Int], Int]) -> Int:
    """Lexicographic comparison of `(path, index)`: -1, 0 or 1."""
    var n = min(len(a[0]), len(b[0]))
    for k in range(n):
        if a[0][k] < b[0][k]:
            return -1
        if a[0][k] > b[0][k]:
            return 1
    if len(a[0]) < len(b[0]):
        return -1
    if len(a[0]) > len(b[0]):
        return 1
    if a[1] < b[1]:
        return -1
    if a[1] > b[1]:
        return 1
    return 0


def _rect_is_finite(r: Rect) -> Bool:
    return r.is_finite()


struct TextRange(Copyable, ImplicitlyCopyable, Movable):
    """Ordered text range spanning one or more `Role.TextRun` descendants of a node."""

    var node: NodeRef
    var start: InnerPosition
    var end: InnerPosition

    def __init__(out self, node: NodeRef, start: InnerPosition, end: InnerPosition):
        self.node = node
        self.start = start
        self.end = end

    @staticmethod
    def new(node: NodeRef, start: InnerPosition, end: InnerPosition) -> TextRange:
        var s = start
        var e = end
        var c = compare_comparable(s.comparable(node), e.comparable(node))
        if c > 0:
            var t = s
            s = e
            e = t
        elif c == 0:
            e = s
        return TextRange(node, s, e)

    def start_position(self) -> TextPosition:
        return TextPosition(self.node, self.start)

    def end_position(self) -> TextPosition:
        return TextPosition(self.node, self.end)

    def is_degenerate(self) -> Bool:
        return compare_comparable(self.start.comparable(self.node), self.end.comparable(self.node)) == 0

    def walk_nodes(self) -> List[NodeRef]:
        var s: InnerPosition
        var e: InnerPosition
        if self.is_degenerate():
            s = self.start
            e = self.start
        else:
            s = self.start.biased_to_start(self.node)
            e = self.end.biased_to_end(self.node)
        var out = List[NodeRef]()
        out.append(s.node)
        if s.node.id() == e.node.id():
            return out^
        for n in following_text_runs(s.node, self.node):
            out.append(n)
            if n.id() == e.node.id():
                break
        return out^

    def text(self) -> String:
        var end_pos = self.start if self.is_degenerate() else self.end
        var is_masked = text_runs_need_masking(self.node)
        var out = String()
        for node in self.walk_nodes():
            if node.role() != Role.TextRun:
                continue
            var n = node._node()
            var lengths = node_character_lengths(n)
            var start_idx = 0
            if node.id() == self.start.node.id():
                start_idx = min(self.start.character_index, len(lengths))
            var end_idx = len(lengths)
            if node.id() == end_pos.node.id():
                end_idx = min(end_pos.character_index, len(lengths))
            if is_masked:
                for _ in range(end_idx - start_idx if end_idx > start_idx else 0):
                    out += PASSWORD_MASKING_CHARACTER
                continue
            var v = node_value(n)
            var value = v.value() if v else String("")
            if start_idx >= end_idx:
                continue
            if start_idx == 0 and end_idx == len(lengths):
                out += value
                continue
            var b0 = 0
            for k in range(start_idx):
                b0 += Int(lengths[k])
            var b1 = b0
            for k in range(start_idx, end_idx):
                b1 += Int(lengths[k])
            out += _slice_or_empty(value, b0, b1)
        return out^

    def bounding_boxes(self) -> List[Rect]:
        var end_pos = self.start if self.is_degenerate() else self.end
        var result = List[Rect]()
        for node in self.walk_nodes():
            if node.role() != Role.TextRun:
                continue
            var n = node._node()
            var rb = node_bounds(n)
            if not rb or not _rect_is_finite(rb.value()):
                return List[Rect]()
            var rect = rb.value()
            var metrics_o = CharacterMetrics.new(node, self.node)
            if not metrics_o:
                return List[Rect]()
            var metrics = metrics_o.value().copy()
            var direction_o = text_direction(node)
            if not direction_o:
                return List[Rect]()
            var direction = direction_o.value()
            var lengths = node_character_lengths(n)
            var start_idx = 0
            if node.id() == self.start.node.id():
                start_idx = min(self.start.character_index, len(lengths))
            var end_idx = len(lengths)
            if node.id() == end_pos.node.id():
                end_idx = min(end_pos.character_index, len(lengths))
            if end_idx < start_idx:
                end_idx = start_idx
            if (start_idx != 0 or end_idx != len(lengths)) and len(lengths) > 0:
                var pixel_start: Float32
                if start_idx < len(lengths):
                    pixel_start = metrics.position(start_idx)
                else:
                    pixel_start = metrics.position(start_idx - 1) + metrics.width(start_idx - 1)
                var pixel_end: Float32
                if end_idx == start_idx:
                    pixel_end = pixel_start
                else:
                    pixel_end = metrics.position(end_idx - 1) + metrics.width(end_idx - 1)
                var ps = Float64(pixel_start)
                var pe = Float64(pixel_end)
                if not isfinite(ps) or not isfinite(pe):
                    return List[Rect]()
                if direction == TextDirection.LeftToRight:
                    var left = rect.x0
                    rect.x0 = left + ps
                    rect.x1 = left + pe
                elif direction == TextDirection.RightToLeft:
                    var right = rect.x1
                    rect.x1 = right - ps
                    rect.x0 = right - pe
                elif direction == TextDirection.TopToBottom:
                    var top = rect.y0
                    rect.y0 = top + ps
                    rect.y1 = top + pe
                else:
                    var bottom = rect.y1
                    rect.y1 = bottom - ps
                    rect.y0 = bottom - pe
            if not _rect_is_finite(rect):
                return List[Rect]()
            var transformed = node.transform().transform_rect_bbox(rect)
            if not _rect_is_finite(transformed):
                return List[Rect]()
            result.append(transformed)
        return result^

    def fix_start_bias(mut self):
        if not self.is_degenerate():
            self.start = self.start.biased_to_start(self.node)

    def set_start(mut self, pos: TextPosition):
        if pos.root_node.id() != self.node.id():
            return
        self.start = pos.inner
        if compare_comparable(self.start.comparable(self.node), self.end.comparable(self.node)) >= 0:
            self.end = self.start
        self.fix_start_bias()

    def set_end(mut self, pos: TextPosition):
        if pos.root_node.id() != self.node.id():
            return
        self.end = pos.inner
        if compare_comparable(self.start.comparable(self.node), self.end.comparable(self.node)) >= 0:
            self.start = self.end
        self.fix_start_bias()

    def to_text_selection(self) -> TextSelection:
        return TextSelection(self.start.downgrade(), self.end.downgrade())

    def downgrade(self) -> WeakRange:
        return WeakRange(
            self.node.id(),
            self.start.downgrade(),
            self.end.downgrade(),
            self.start.comparable(self.node),
            self.end.comparable(self.node),
        )

    def __eq__(self, other: TextRange) -> Bool:
        return self.node.id() == other.node.id() and self.start == other.start and self.end == other.end


@fieldwise_init
struct WeakRange(Copyable, Movable):
    """Detached handle to a `TextRange` that can be re-validated against a live `A11yTree`."""

    var node_id: NodeId
    var start: WeakPosition
    var end: WeakPosition
    var start_comparable: Tuple[List[Int], Int]
    var end_comparable: Tuple[List[Int], Int]

    def upgrade_node(self, mut tree: A11yTree) -> Optional[NodeRef]:
        var n = node_by_id(tree, self.node_id)
        if n and supports_text_ranges(n.value()):
            return n
        return None

    def upgrade(self, mut tree: A11yTree) -> Optional[TextRange]:
        var node = self.upgrade_node(tree)
        if not node:
            return None
        var nd = node.value()
        var s = InnerPosition.upgrade(nd.tree, nd.id(), self.start)
        if not s:
            return None
        var e = InnerPosition.upgrade(nd.tree, nd.id(), self.end)
        if not e:
            return None
        return Optional[TextRange](TextRange.new(nd, s.value(), e.value()))
