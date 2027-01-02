# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text/node.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inherited text properties and NodeRef text entry points (part 84.8).

Rust `impl NodeRef` methods are free functions taking the `NodeRef`.

Deviations:
- The Rust `TextFormatKey` is compared field by field with `PartialEq`. Here it is a `String`
  that encodes every field, with `None` and `Some(..)` kept distinct, so `==` on the keys is the
  same test.
- `text_runs()`, `following_text_runs()` and `preceding_text_runs()` are not lazy filtered
  iterators. `text_runs(node)` collects the `text_node_filter` runs under `node` in document order
  (Include TextRun, ExcludeSubtree text inputs and document roots, ExcludeNode otherwise).
  `following_text_runs(node, root)` is the runs after `node` in that list, `preceding_text_runs`
  the runs before it, nearest first; both are empty when `node` is the root or not in the list.
- `hit_test` is specialised to `text_node_filter` (the only filter text uses).
- Rust `TreeView::Delta` does not exist in the Mojo port, so `tree_node_cap` is the node count.
"""
from std.collections import Optional
from std.math import floor, isfinite

from rune_a11y.model.props import (
    text_selection as node_text_selection,
    level as node_level,
    list_style as node_list_style,
    text_direction as node_text_direction,
    url as node_url,
    is_spelling_error as node_is_spelling_error,
)
from rune_a11y.roles import ListStyle, Role, TextDirection
from rune_a11y.text.mod import InnerPosition, TextPosition
from rune_a11y.text.range import TextRange
from rune_a11y.tree.node_ref import NodeRef


def is_text_input_role(role: Role) -> Bool:
    return (
        role == Role.TextInput
        or role == Role.MultilineTextInput
        or role == Role.SearchInput
        or role == Role.DateInput
        or role == Role.DateTimeInput
        or role == Role.WeekInput
        or role == Role.MonthInput
        or role == Role.TimeInput
        or role == Role.EmailInput
        or role == Role.NumberInput
        or role == Role.PasswordInput
        or role == Role.PhoneNumberInput
        or role == Role.UrlInput
        or role == Role.EditableComboBox
        or role == Role.SpinButton
    )


def is_text_input(node: NodeRef) -> Bool:
    return is_text_input_role(node.role())


def is_password_input(node: NodeRef) -> Bool:
    return node.role() == Role.PasswordInput


def text_direction(node: NodeRef) -> Optional[TextDirection]:
    """`NodeRef::text_direction`: inherited from the nearest ancestor that sets one."""
    var cur = Optional[NodeRef](node)
    while cur:
        var n = cur.value()
        var d = node_text_direction(n._node())
        if d:
            return d
        cur = n.parent_ref()
    return None


def _is_text_root(role: Role) -> Bool:
    return role == Role.Document or role == Role.RootWebArea


def has_text_runs(node: NodeRef) -> Bool:
    """`text_runs().next().is_some()`."""
    for child in node.children():
        var role = child.role()
        if role == Role.TextRun:
            return True
        if is_text_input_role(role) or _is_text_root(role) or role == Role.Terminal:
            continue
        if has_text_runs(child):
            return True
    return False


def supports_text_ranges(node: NodeRef) -> Bool:
    var role = node.role()
    if _is_text_root(role):
        return True
    return (is_text_input_role(role) or role == Role.Label or role == Role.Terminal) and has_text_runs(node)


def _dir_code(d: Optional[TextDirection]) -> String:
    if not d:
        return "n"
    var v = d.value()
    if v == TextDirection.LeftToRight:
        return "l"
    if v == TextDirection.RightToLeft:
        return "r"
    if v == TextDirection.TopToBottom:
        return "t"
    return "b"


def _style_code(s: Optional[ListStyle]) -> String:
    if not s:
        return "n"
    var v = s.value()
    if v == ListStyle.Circle:
        return "c"
    if v == ListStyle.Disc:
        return "d"
    if v == ListStyle.Image:
        return "i"
    if v == ListStyle.Numeric:
        return "u"
    if v == ListStyle.Square:
        return "s"
    return "o"


def _opt_str(s: Optional[String]) -> String:
    if not s:
        return "n"
    return "s" + String(s.value().byte_length()) + ":" + s.value()


def text_format_key(node: NodeRef) -> String:
    var heading = String("n")
    var in_code = False
    var in_blockquote = False
    var list_item = String("n")
    var link_url = String("n")
    var cur = Optional[NodeRef](node)
    for _ in range(node.tree[].node_count()):
        if not cur:
            break
        var n = cur.value()
        var role = n.role()
        if is_text_input_role(role) or _is_text_root(role) or role == Role.Terminal:
            break
        if role == Role.Link and link_url == "n":
            link_url = "y" + _opt_str(node_url(n._node()))
        elif role == Role.Code:
            in_code = True
        elif role == Role.Heading and heading == "n":
            var lv = node_level(n._node())
            heading = "y" + (String(lv.value()) if lv else String("n"))
        elif role == Role.Blockquote:
            in_blockquote = True
        elif role == Role.ListItem and list_item == "n":
            var style = Optional[ListStyle]()
            var p = n.parent_ref()
            if p and p.value().role() == Role.List:
                style = node_list_style(p.value()._node())
            if not style:
                style = node_list_style(n._node())
            list_item = "y" + _style_code(style)
        cur = n.parent_ref()
    return (
        _opt_str(node.language())
        + "|" + _dir_code(text_direction(node))
        + "|" + ("1" if node_is_spelling_error(node._node()) else "0")
        + "|" + heading
        + "|" + ("1" if in_code else "0")
        + "|" + ("1" if in_blockquote else "0")
        + "|" + list_item
        + "|" + link_url
    )


def text_attributes_differ(a: NodeRef, b: NodeRef) -> Bool:
    return text_format_key(a) != text_format_key(b)


# ---------------------------------------------------------------- 84.8 additions

from rune_a11y.filter import FilterResult
from rune_a11y.geometry import Point, Rect
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import (
    character_lengths as node_character_lengths,
    character_positions as node_character_positions,
    character_widths as node_character_widths,
    bounds as node_bounds_prop,
    clips_children as node_clips_children_prop,
    value as node_value_prop,
)

comptime DEFAULT_PAGE_LINES = 20
comptime PASSWORD_MASKING_CHARACTER = "\u2022"


def tree_node_cap(node: NodeRef) -> Int:
    return node.tree[].node_count()


def text_node_filter(root_id: NodeId, node: NodeRef) -> FilterResult:
    var role = node.role()
    if node.id() == root_id or role == Role.TextRun:
        return FilterResult.Include
    if is_text_input_role(role) or role == Role.Document or role == Role.RootWebArea or role == Role.Terminal:
        return FilterResult.ExcludeSubtree
    return FilterResult.ExcludeNode


def _collect_runs(root_id: NodeId, node: NodeRef, mut out: List[NodeRef]):
    for child in node.children():
        var r = text_node_filter(root_id, child)
        if r == FilterResult.Include:
            out.append(child)
        elif r == FilterResult.ExcludeNode:
            _collect_runs(root_id, child, out)


def text_runs(node: NodeRef) -> List[NodeRef]:
    """`NodeRef::text_runs`: `filtered_children(text_node_filter)` collected in order."""
    var out = List[NodeRef]()
    _collect_runs(node.id(), node, out)
    return out^


def following_text_runs(node: NodeRef, root: NodeRef) -> List[NodeRef]:
    var out = List[NodeRef]()
    if node.id() == root.id():
        return out^
    var runs = text_runs(root)
    var seen = False
    for r in runs:
        if seen:
            out.append(r)
        elif r.id() == node.id():
            seen = True
    return out^


def preceding_text_runs(node: NodeRef, root: NodeRef) -> List[NodeRef]:
    """Runs before `node`, nearest first."""
    var out = List[NodeRef]()
    if node.id() == root.id():
        return out^
    var runs = text_runs(root)
    var idx = -1
    for k in range(len(runs)):
        if runs[k].id() == node.id():
            idx = k
            break
    if idx < 0:
        return out^
    var k = idx
    while k > 0:
        k -= 1
        out.append(runs[k])
    return out^


def relative_index_path(node: NodeRef, ancestor_id: NodeId) -> List[Int]:
    var path = List[Int]()
    var cur = node
    while cur.id() != ancestor_id:
        var pi = cur.parent_and_index()
        if not pi:
            break
        path.append(pi.value()[1])
        cur = pi.value()[0]
    var rev = List[Int]()
    var k = len(path)
    while k > 0:
        k -= 1
        rev.append(path[k])
    return rev^


def characters(node: NodeRef) -> List[String]:
    var n = node._node()
    var v = node_value_prop(n)
    var value = v.value() if v else String("")
    var out = List[String]()
    var end = 0
    for ln in node_character_lengths(n):
        var start = end
        end += Int(ln)
        out.append(_slice_or_empty(value, start, end))
    return out^


def _slice_or_empty(value: String, a: Int, b: Int) -> String:
    """`value.get(a..b).unwrap_or_default()`."""
    var n = value.byte_length()
    if a > b or b > n:
        return String("")
    var bytes = value.as_bytes()
    if a < n and (Int(bytes[a]) & 0xC0) == 0x80:
        return String("")
    if b < n and (Int(bytes[b]) & 0xC0) == 0x80:
        return String("")
    return String(value[byte=a:b])


def has_distinct_items(items: List[String]) -> Bool:
    if len(items) == 0:
        return False
    for k in range(1, len(items)):
        if items[k] != items[0]:
            return True
    return False


def text_runs_need_masking(node: NodeRef) -> Bool:
    if not is_password_input(node):
        return False
    var all = List[String]()
    for r in text_runs(node):
        for c in characters(r):
            all.append(c)
    return has_distinct_items(all)


def _is_doc_role(role: Role) -> Bool:
    return role == Role.Document or role == Role.RootWebArea


def document_start_inner(node: NodeRef) raises -> InnerPosition:
    var runs = text_runs(node)
    if len(runs) > 0:
        return InnerPosition(runs[0], 0)
    if _is_doc_role(node.role()):
        return InnerPosition(node, 0)
    raise Error("text_runs must be non-empty")


def document_end_inner(node: NodeRef) raises -> InnerPosition:
    var runs = text_runs(node)
    if len(runs) > 0:
        var last = runs[len(runs) - 1]
        return InnerPosition(last, len(node_character_lengths(last._node())))
    if _is_doc_role(node.role()):
        return InnerPosition(node, 0)
    raise Error("text_runs must be non-empty")


def document_start(node: NodeRef) raises -> TextPosition:
    return TextPosition(node, document_start_inner(node))


def document_end(node: NodeRef) raises -> TextPosition:
    return TextPosition(node, document_end_inner(node))


def document_range(node: NodeRef) raises -> TextRange:
    return TextRange.new(node, document_start_inner(node), document_end_inner(node))


def text_selection(node: NodeRef) -> Optional[TextRange]:
    var sel = node_text_selection(node._node())
    if not sel:
        return None
    var anchor = InnerPosition.clamped_upgrade(node.tree, node.id(), sel.value().anchor)
    if not anchor:
        return None
    var focus = InnerPosition.clamped_upgrade(node.tree, node.id(), sel.value().focus)
    if not focus:
        return None
    return Optional[TextRange](TextRange.new(node, anchor.value(), focus.value()))


def text_selection_anchor(node: NodeRef) -> Optional[TextPosition]:
    var sel = node_text_selection(node._node())
    if not sel:
        return None
    var anchor = InnerPosition.clamped_upgrade(node.tree, node.id(), sel.value().anchor)
    if not anchor:
        return None
    return Optional[TextPosition](TextPosition(node, anchor.value()))


def text_selection_focus(node: NodeRef) -> Optional[TextPosition]:
    var sel = node_text_selection(node._node())
    if not sel:
        return None
    var focus = InnerPosition.clamped_upgrade(node.tree, node.id(), sel.value().focus)
    if not focus:
        return None
    return Optional[TextPosition](TextPosition(node, focus.value()))


@fieldwise_init
struct _HitFrame(Copyable, Movable):
    var is_test: Bool
    var node: NodeRef
    var pt: Point


def hit_test(root: NodeRef, point: Point) -> Optional[Tuple[NodeRef, Point]]:
    """`NodeRef::hit_test` with `text_node_filter(root.id(), _)` as the filter."""
    if not point.is_finite():
        return None
    var root_id = root.id()
    var stack = List[_HitFrame]()
    stack.append(_HitFrame(False, root, point))
    while len(stack) > 0:
        var frame = stack.pop()
        var node = frame.node
        var pt = frame.pt
        if frame.is_test:
            var rb = node.raw_bounds()
            if rb and rb.value().contains(pt):
                return Optional[Tuple[NodeRef, Point]]((node, pt))
            continue
        var res = text_node_filter(root_id, node)
        if res == FilterResult.ExcludeSubtree:
            continue
        if node.clips_children():
            var rb2 = node.raw_bounds()
            if rb2 and not rb2.value().contains(pt):
                continue
        if res == FilterResult.Include:
            stack.append(_HitFrame(True, node, pt))
        for child in node.children():
            var child_pt = child.direct_transform().inverse() * pt
            if child_pt.is_finite():
                stack.append(_HitFrame(False, child, child_pt))
    return None


def text_position_at_point(node: NodeRef, point: Point) raises -> TextPosition:
    if not point.is_finite():
        return document_start(node)
    var hit = hit_test(node, point)
    if hit:
        var hn = hit.value()[0]
        if hn.role() == Role.TextRun:
            return TextPosition(node, InnerPosition(hn, character_index_at_point(hn, node, hit.value()[1])))
    var runs = text_runs(node)
    if len(runs) > 0:
        var rect = runs[0].bounding_box_in_coordinate_space(node)
        if rect:
            var origin = rect.value().origin()
            if point.x < origin.x or point.y < origin.y:
                return document_start(node)
    var k = len(runs)
    while k > 0:
        k -= 1
        var run = runs[k]
        var rect = run.bounding_box_in_coordinate_space(node)
        var dir = text_direction(run)
        if rect and dir:
            var r = rect.value()
            var past_end: Bool
            var d = dir.value()
            if d == TextDirection.LeftToRight:
                past_end = point.y >= r.y0 and point.y < r.y1 and point.x >= r.x1
            elif d == TextDirection.RightToLeft:
                past_end = point.y >= r.y0 and point.y < r.y1 and point.x < r.x0
            elif d == TextDirection.TopToBottom:
                past_end = point.x >= r.x0 and point.x < r.x1 and point.y >= r.y1
            else:
                past_end = point.x >= r.x0 and point.x < r.x1 and point.y < r.y0
            if past_end:
                return TextPosition(node, InnerPosition(run, len(node_character_lengths(run._node()))))
    return document_end(node)


def line_range_from_index(node: NodeRef, line_index: Int) raises -> Optional[TextRange]:
    if line_index > tree_node_cap(node):
        return None
    var pos = document_start(node)
    for step in range(line_index):
        if pos.is_document_end():
            return None
        var line_end = pos.forward_to_line_end()
        if line_end.is_document_end():
            if line_end.inner.is_paragraph_end() and step + 1 == line_index:
                return Optional[TextRange](line_end.to_degenerate_range())
            return None
        var nxt = line_end.biased_to_start()
        var c = nxt.partial_cmp(pos)
        if not (c and c.value() > 0):
            return None
        pos = nxt
    var end: TextPosition
    if pos.is_document_end():
        end = pos
    else:
        end = pos.forward_to_line_end()
        var c2 = end.partial_cmp(pos)
        if not (c2 and c2.value() > 0):
            return None
    return Optional[TextRange](TextRange.new(node, pos.inner, end.inner))


def _byte_end_of(lengths: List[UInt8], n: Int) -> Int:
    var total = 0
    for k in range(n):
        total += Int(lengths[k])
    return total


def text_position_from_global_usv_index(node: NodeRef, index: Int) raises -> Optional[TextPosition]:
    var is_masked = text_runs_need_masking(node)
    var total = 0
    for run in text_runs(node):
        var rn = run._node()
        var lengths = node_character_lengths(rn)
        if is_masked:
            var next_total = total + len(lengths)
            if index >= total and index < next_total:
                return Optional[TextPosition](TextPosition(node, InnerPosition(run, index - total)))
            total = next_total
            continue
        var v = node_value_prop(rn)
        var text = v.value() if v else String("")
        var run_len = usv_count_of(text)
        var next_total = total + run_len
        if index >= total and index < next_total:
            var rel = index - total
            var byte_off = 0
            var usv_off = 0
            for ci in range(len(lengths)):
                var next_byte = byte_off + Int(lengths[ci])
                var c_usv = usv_count_of(_slice_or_empty(text, byte_off, next_byte))
                if rel >= usv_off and rel < usv_off + c_usv:
                    return Optional[TextPosition](TextPosition(node, InnerPosition(run, ci)))
                byte_off = next_byte
                usv_off += c_usv
            return None
        total = next_total
    if index == total:
        return Optional[TextPosition](document_end(node))
    return None


def text_position_from_global_utf16_index(node: NodeRef, index: Int) raises -> Optional[TextPosition]:
    var is_masked = text_runs_need_masking(node)
    var total = 0
    for run in text_runs(node):
        var rn = run._node()
        var lengths = node_character_lengths(rn)
        if is_masked:
            var next_total = total + len(lengths)
            if index >= total and index < next_total:
                return Optional[TextPosition](TextPosition(node, InnerPosition(run, index - total)))
            total = next_total
            continue
        var v = node_value_prop(rn)
        var text = v.value() if v else String("")
        var run_u16 = utf16_count_of(text)
        var next_total = total + run_u16
        if index >= total and index < next_total:
            var rel = index - total
            var byte_off = 0
            var u16_off = 0
            for ci in range(len(lengths)):
                var next_byte = byte_off + Int(lengths[ci])
                var c_u16 = utf16_count_of(_slice_or_empty(text, byte_off, next_byte))
                if rel >= u16_off and rel < u16_off + c_u16:
                    return Optional[TextPosition](TextPosition(node, InnerPosition(run, ci)))
                byte_off = next_byte
                u16_off += c_u16
            return None
        total = next_total
    if index == total:
        return Optional[TextPosition](document_end(node))
    return None


def usv_count_of(s: String) -> Int:
    var n = 0
    for b in s.as_bytes():
        if (Int(b) & 0xC0) != 0x80:
            n += 1
    return n


def utf16_count_of(s: String) -> Int:
    var n = 0
    for b in s.as_bytes():
        var c = Int(b)
        if (c & 0xC0) != 0x80:
            n += 2 if c >= 0xF0 else 1
    return n


def positive_finite_height(node: NodeRef) -> Optional[Float64]:
    """Transformed height of `node` only when its raw bounds are finite and non-inverted."""
    var raw_o = node_bounds_prop(node._node())
    if not raw_o:
        return None
    var raw = raw_o.value()
    if not (
        isfinite(raw.x0)
        and isfinite(raw.y0)
        and isfinite(raw.x1)
        and isfinite(raw.y1)
        and raw.x1 > raw.x0
        and raw.y1 > raw.y0
    ):
        return None
    var bb = node.bounding_box()
    if not bb:
        return None
    var h = bb.value().height()
    if isfinite(h) and h > 0.0:
        return Optional[Float64](h)
    return None


def viewport_height(container: NodeRef) -> Optional[Float64]:
    var best = positive_finite_height(container)
    var cur = container.parent_ref()
    for _ in range(tree_node_cap(container)):
        if not cur:
            break
        var ancestor = cur.value()
        if ancestor.role() == Role.ScrollView or node_clips_children_prop(ancestor._node()):
            var h = positive_finite_height(ancestor)
            if h:
                if best:
                    best = Optional[Float64](min(best.value(), h.value()))
                else:
                    best = h
        cur = ancestor.parent_ref()
    return best


def page_lines_from_bounds(container: NodeRef, line_height: Optional[Float64]) -> Int:
    """`floor(viewport_height / line_height)` clamped to `>= 1`, or `DEFAULT_PAGE_LINES`."""
    if not line_height:
        return DEFAULT_PAGE_LINES
    var lh = line_height.value()
    if not (isfinite(lh) and lh > 0.0):
        return DEFAULT_PAGE_LINES
    var vh = viewport_height(container)
    if not vh:
        return DEFAULT_PAGE_LINES
    var ratio = floor(vh.value() / lh)
    if not (isfinite(ratio) and ratio >= 1.0):
        return 1
    if ratio >= 9.0e18:
        return Int.max
    return Int(ratio)


def run_character_len(node: NodeRef) -> Int:
    if node.role() == Role.TextRun:
        return len(node_character_lengths(node._node()))
    return 0


def character_index_at_point(node: NodeRef, root_node: NodeRef, point: Point) -> Int:
    if not isfinite(point.x) or not isfinite(point.y):
        return 0
    var n = node._node()
    var rect_o = node_bounds_prop(n)
    if not rect_o:
        return 0
    var rect = rect_o.value()
    var lengths = node_character_lengths(n)
    var metrics = CharacterMetrics.new(node, root_node)
    if not metrics:
        return 0
    var dir = text_direction(node)
    if not dir:
        return 0
    var m = metrics.value().copy()
    var i = len(lengths)
    while i > 0:
        i -= 1
        var pos = m.position(i)
        var width = m.width(i)
        if not isfinite(pos) or not isfinite(width) or width < 0.0:
            continue
        var rel: Float64
        var d = dir.value()
        if d == TextDirection.LeftToRight:
            rel = point.x - rect.x0
        elif d == TextDirection.RightToLeft:
            rel = rect.x1 - point.x
        elif d == TextDirection.TopToBottom:
            rel = point.y - rect.y0
        else:
            rel = rect.y1 - point.y
        var start = Float64(pos)
        if rel >= start and rel < start + Float64(width):
            return i
    return len(lengths)


struct CharacterMetrics(Copyable, Movable):
    var positions: List[Float32]
    var widths: List[Float32]
    var is_password: Bool

    def __init__(out self, var positions: List[Float32], var widths: List[Float32], is_password: Bool):
        self.positions = positions^
        self.widths = widths^
        self.is_password = is_password

    @staticmethod
    def new(node: NodeRef, root_node: NodeRef) -> Optional[CharacterMetrics]:
        var is_password = is_password_input(root_node)
        var n = node._node()
        var lengths = node_character_lengths(n)
        if len(lengths) == 0:
            return Optional[CharacterMetrics](CharacterMetrics(List[Float32](), List[Float32](), is_password))
        var p = node_character_positions(n)
        if not p:
            return None
        var w = node_character_widths(n)
        if not w:
            return None
        var positions = p.value().copy()
        var widths = w.value().copy()
        if is_password:
            if len(positions) == 0 or len(widths) == 0:
                return None
        elif len(positions) < len(lengths) or len(widths) < len(lengths):
            return None
        return Optional[CharacterMetrics](CharacterMetrics(positions^, widths^, is_password))

    def position(self, index: Int) -> Float32:
        if self.is_password:
            var step: Float32
            if len(self.positions) >= 2:
                step = self.positions[1] - self.positions[0]
            else:
                step = self.widths[0]
            return self.positions[0] + Float32(index) * step
        return self.positions[index]

    def width(self, index: Int) -> Float32:
        if self.is_password:
            return self.widths[0]
        return self.widths[index]


def node_value_string(node: NodeRef) raises -> Optional[String]:
    """`NodeRef::value`: the node's value (password-masked when it needs masking), else the text
    of its document range for a single-line text range root, else None."""
    var vo = node_value_prop(node._node())
    if vo:
        var value = vo.value()
        if not is_password_input(node):
            return Optional[String](value)
        var count: Int
        if supports_text_ranges(node):
            if not text_runs_need_masking(node):
                return Optional[String](value)
            count = 0
            for r in text_runs(node):
                count += len(node_character_lengths(r._node()))
        else:
            var chars = List[String]()
            var k = 0
            var n = value.byte_length()
            while k < n:
                var ln = 1
                var lead = Int(value.as_bytes()[k])
                if lead >= 0xF0:
                    ln = 4
                elif lead >= 0xE0:
                    ln = 3
                elif lead >= 0xC0:
                    ln = 2
                chars.append(String(value[byte=k : k + ln]))
                k += ln
            if not has_distinct_items(chars):
                return Optional[String](value)
            count = len(chars)
        var out = String()
        for _ in range(count):
            out += PASSWORD_MASKING_CHARACTER
        return Optional[String](out^)
    if supports_text_ranges(node) and not node.is_multiline():
        return Optional[String](document_range(node).text())
    return None
