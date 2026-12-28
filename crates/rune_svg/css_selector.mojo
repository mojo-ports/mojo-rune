# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/selector.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded CSS selector parser and matcher against an XML ancestor stack.

Budget charges follow the Rust order exactly: the matcher's work count decides when
MAX_CSS_MATCH_BUDGET is exceeded, so the memo and sibling walks charge the same way.
"""

from std.collections import Set

from rune_svg.limits import (
    CompileBudget,
    MAX_CSS_DESCENDANT_COMBINATORS,
    MAX_CSS_SELECTOR_COMPONENTS,
)
from rune_svg.svg_bytes import sub, trim, trim_start, starts_with_at, split_ascii_ws, eq_ignore_ascii_case
from rune_svg.xml_mod import XmlDoc
from rune_svg.xml_types import NodeId, NO_NODE, NODE_ELEMENT, NS_SVG

# Combinator kinds.
comptime COMB_DESCENDANT = 0
comptime COMB_CHILD = 1
comptime COMB_ADJACENT = 2
comptime COMB_GENERAL = 3

# Attribute matcher operators.
comptime ATTR_PRESENT = 0
comptime ATTR_EXACT = 1
comptime ATTR_WHITESPACE_WORD = 2
comptime ATTR_DASH_PREFIX = 3
comptime ATTR_PREFIX = 4
comptime ATTR_SUFFIX = 5
comptime ATTR_SUBSTRING = 6

comptime INLINE_FAILED_PARTS = 16
comptime INLINE_FAILED_DEPTH = 64


@fieldwise_init
struct AttrMatcher(Copyable, ImplicitlyCopyable, Movable):
    var name: String
    var op: Int
    var value: String


@fieldwise_init
struct CompoundSelector(Copyable, Movable):
    var has_tag: Bool
    var tag: String
    var ids: List[String]
    var classes: List[String]
    var attrs: List[AttrMatcher]
    var first_child: Bool
    var last_child: Bool
    var unsupported: Bool

    @staticmethod
    def empty() -> CompoundSelector:
        return CompoundSelector(False, String(""), List[String](), List[String](), List[AttrMatcher](), False, False, False)


@fieldwise_init
struct Selector(Copyable, Movable):
    var parts: List[CompoundSelector]
    var combinators: List[Int]
    var spec0: Int
    var spec1: Int
    var spec2: Int


@fieldwise_init
struct ElementKey(Copyable, ImplicitlyCopyable, Movable):
    """Pre-extracted (tag, id, class) of the rightmost candidate element."""

    var tag: String
    var has_id: Bool
    var id: String
    var has_class: Bool
    var class_: String


@fieldwise_init
struct _Compound(Copyable, Movable):
    var compound: CompoundSelector
    var consumed: Int
    var comps: Int
    var s0: Int
    var s1: Int
    var s2: Int


def _is_ident_start(b: UInt8) -> Bool:
    return (65 <= b <= 90) or (97 <= b <= 122) or b == 95 or b == 45 or b >= 128


def _is_ident_char(b: UInt8) -> Bool:
    return (48 <= b <= 57) or (65 <= b <= 90) or (97 <= b <= 122) or b == 95 or b == 45 or b >= 128


def _parse_compound(s: String) -> _Compound:
    var bytes = s.as_bytes()
    var n = len(bytes)
    var i = 0
    var out = CompoundSelector.empty()
    var comps = 0
    var s0 = 0
    var s1 = 0
    var s2 = 0
    if i < n and bytes[i] == 42:
        i += 1
        comps += 1
    elif i < n and _is_ident_start(bytes[i]):
        var start = i
        while i < n and _is_ident_char(bytes[i]):
            i += 1
        out.has_tag = True
        out.tag = sub(s, start, i)
        comps += 1
        s2 += 1
    while i < n:
        var c = bytes[i]
        if c == 35:  # '#'
            i += 1
            var start = i
            while i < n and _is_ident_char(bytes[i]):
                i += 1
            if i == start:
                return _Compound(out^, 0, 0, s0, s1, s2)
            out.ids.append(sub(s, start, i))
            comps += 1
            s0 += 1
        elif c == 46:  # '.'
            i += 1
            var start = i
            while i < n and _is_ident_char(bytes[i]):
                i += 1
            if i == start:
                return _Compound(out^, 0, 0, s0, s1, s2)
            out.classes.append(sub(s, start, i))
            comps += 1
            s1 += 1
        elif c == 91:  # '['
            var close = _find_byte(bytes, 93, i + 1)
            if close < 0:
                return _Compound(out^, 0, 0, s0, s1, s2)
            var body = trim(sub(s, i + 1, close))
            var m = _parse_attr_matcher(body)
            if m:
                out.attrs.append(m.value())
                comps += 1
                s1 += 1
            else:
                out.unsupported = True
            i = close + 1
        elif c == 58:  # ':'
            i += 1
            var is_pseudo_el = i < n and bytes[i] == 58
            if is_pseudo_el:
                i += 1
            var start = i
            while i < n and _is_ident_char(bytes[i]):
                i += 1
            var name = sub(s, start, i)
            if i < n and bytes[i] == 40:  # '('
                var close = _find_byte(bytes, 41, i + 1)
                if close < 0:
                    return _Compound(out^, 0, 0, s0, s1, s2)
                i = close + 1
                out.unsupported = True
            elif not is_pseudo_el and eq_ignore_ascii_case(name, "first-child"):
                out.first_child = True
            elif not is_pseudo_el and eq_ignore_ascii_case(name, "last-child"):
                out.last_child = True
            else:
                out.unsupported = True
            comps += 1
            s1 += 1
        else:
            break
    return _Compound(out^, i, comps, s0, s1, s2)


def _find_byte[o: ImmOrigin](bytes: Span[UInt8, o], needle: UInt8, start: Int) -> Int:
    for k in range(start, len(bytes)):
        if bytes[k] == needle:
            return k
    return -1


def _parse_attr_matcher(body: String) -> Optional[AttrMatcher]:
    var bytes = body.as_bytes()
    var i = 0
    while i < len(bytes) and _is_ident_char(bytes[i]):
        i += 1
    if i == 0:
        return None
    var name = sub(body, 0, i)
    var rest = trim_start(sub(body, i, len(bytes)))
    if rest.byte_length() == 0:
        return Optional(AttrMatcher(name, ATTR_PRESENT, String("")))
    var rb = rest.as_bytes()
    var op: Int
    var after_start: Int
    if starts_with_at(rest, 0, "~="):
        op = ATTR_WHITESPACE_WORD
        after_start = 2
    elif starts_with_at(rest, 0, "|="):
        op = ATTR_DASH_PREFIX
        after_start = 2
    elif starts_with_at(rest, 0, "^="):
        op = ATTR_PREFIX
        after_start = 2
    elif starts_with_at(rest, 0, "$="):
        op = ATTR_SUFFIX
        after_start = 2
    elif starts_with_at(rest, 0, "*="):
        op = ATTR_SUBSTRING
        after_start = 2
    elif rb[0] == 61:
        op = ATTR_EXACT
        after_start = 1
    else:
        return None
    var v = trim(sub(rest, after_start, len(rb)))
    var vb = v.as_bytes()
    var unquoted = v
    if len(vb) >= 2 and vb[0] == 34 and vb[len(vb) - 1] == 34:
        unquoted = sub(v, 1, len(vb) - 1)
    elif len(vb) >= 2 and vb[0] == 39 and vb[len(vb) - 1] == 39:
        unquoted = sub(v, 1, len(vb) - 1)
    return Optional(AttrMatcher(name, op, unquoted))


def _parse_selector_text(raw: String) raises -> Optional[Selector]:
    var s = trim(raw)
    if s.byte_length() == 0:
        return None
    var parts = List[CompoundSelector]()
    var combinators = List[Int]()
    var components = 0
    var descendants = 0
    var spec0 = 0
    var spec1 = 0
    var spec2 = 0
    while s.byte_length() > 0:
        var c = _parse_compound(s)
        if c.consumed == 0:
            return None
        components += c.comps
        if components > MAX_CSS_SELECTOR_COMPONENTS:
            raise Error(
                "SVG CSS selector exceeds maximum " + String(MAX_CSS_SELECTOR_COMPONENTS) + " components"
            )
        spec0 += c.s0
        spec1 += c.s1
        spec2 += c.s2
        parts.append(c.compound.copy())
        s = sub(s, c.consumed, s.byte_length())
        var before_ws = s.byte_length()
        s = trim_start(s)
        if s.byte_length() == 0:
            break
        var sb = s.as_bytes()
        var comb: Int
        if sb[0] == 62:  # '>'
            s = trim_start(sub(s, 1, len(sb)))
            comb = COMB_CHILD
        elif sb[0] == 43:  # '+'
            s = trim_start(sub(s, 1, len(sb)))
            comb = COMB_ADJACENT
        elif sb[0] == 126:  # '~'
            s = trim_start(sub(s, 1, len(sb)))
            comb = COMB_GENERAL
        elif s.byte_length() < before_ws:
            descendants += 1
            if descendants > MAX_CSS_DESCENDANT_COMBINATORS:
                raise Error(
                    "SVG CSS selector exceeds maximum "
                    + String(MAX_CSS_DESCENDANT_COMBINATORS)
                    + " descendant combinators"
                )
            comb = COMB_DESCENDANT
        else:
            return None
        combinators.append(comb)
    if len(parts) == 0 or len(parts) != len(combinators) + 1:
        return None
    return Optional(Selector(parts^, combinators^, spec0, spec1, spec2))


def parse_selector(raw: String) raises -> Optional[Selector]:
    return _parse_selector_text(raw)


@fieldwise_init
struct _MatchFrame(Copyable, ImplicitlyCopyable, Movable):
    """kind 0 = Visit(p, anc, node), kind 1 = MarkFailed(p, anc, node)."""

    var kind: Int
    var p: Int
    var anc: Int
    var node: NodeId


struct FailedMemo(Movable):
    var bits: List[UInt64]
    var spill: Set[Int]

    def __init__(out self):
        self.bits = List[UInt64]()
        for _ in range(INLINE_FAILED_PARTS):
            self.bits.append(0)
        self.spill = Set[Int]()


def _spill_key(p: Int, anc: Int, node: NodeId) -> Int:
    return ((p << 20) | anc) << 32 | node


def _memo_node(comb: Int, anc: Int, right_node: NodeId, ancestors: List[NodeId]) -> NodeId:
    if comb == COMB_CHILD or comb == COMB_DESCENDANT:
        return ancestors[anc]
    return right_node


def _memo_contains(
    failed: FailedMemo, p: Int, anc: Int, right_node: NodeId, comb: Int, ancestors: List[NodeId]
) -> Bool:
    var node = _memo_node(comb, anc, right_node, ancestors)
    if p < INLINE_FAILED_PARTS and anc < INLINE_FAILED_DEPTH and ancestors[anc] == node:
        return (failed.bits[p] & (UInt64(1) << UInt64(anc))) != 0
    return _spill_key(p, anc, node) in failed.spill


def _memo_mark(
    mut failed: FailedMemo, p: Int, anc: Int, right_node: NodeId, comb: Int, ancestors: List[NodeId]
):
    var node = _memo_node(comb, anc, right_node, ancestors)
    if p < INLINE_FAILED_PARTS and anc < INLINE_FAILED_DEPTH and ancestors[anc] == node:
        failed.bits[p] = failed.bits[p] | (UInt64(1) << UInt64(anc))
    else:
        failed.spill.add(_spill_key(p, anc, node))


def _prev_element_sibling(doc: XmlDoc, node: NodeId, mut budget: CompileBudget) raises -> NodeId:
    var cur = doc.nodes[node].prev_sibling
    while cur != NO_NODE:
        budget.charge_css_work(1)
        if doc.nodes[cur].kind == NODE_ELEMENT:
            return cur
        cur = doc.nodes[cur].prev_sibling
    return NO_NODE


def _next_element_sibling(doc: XmlDoc, node: NodeId, mut budget: CompileBudget) raises -> NodeId:
    var cur = doc.nodes[node].next_sibling
    while cur != NO_NODE:
        budget.charge_css_work(1)
        if doc.nodes[cur].kind == NODE_ELEMENT:
            return cur
        cur = doc.nodes[cur].next_sibling
    return NO_NODE


def _words_contain(value: String, want: String) raises -> Bool:
    for w in split_ascii_ws(value):
        if w == want:
            return True
    return False


def _matches_compound_tail(
    doc: XmlDoc,
    node: NodeId,
    has_id: Bool,
    id: String,
    has_class: Bool,
    class_: String,
    c: CompoundSelector,
    mut budget: CompileBudget,
) raises -> Bool:
    if len(c.ids) > 0:
        if not has_id:
            return False
        for want in c.ids:
            if id != want:
                return False
    if len(c.classes) > 0:
        if not has_class:
            return False
        for want in c.classes:
            if not _words_contain(class_, want):
                return False
    for m in c.attrs:
        var val = doc.attr(node, m.name)
        if not val:
            return False
        var v = val.value()
        var ok: Bool
        if m.op == ATTR_PRESENT:
            ok = True
        elif m.op == ATTR_EXACT:
            ok = v == m.value
        elif m.op == ATTR_WHITESPACE_WORD:
            ok = _words_contain(v, m.value)
        elif m.op == ATTR_DASH_PREFIX:
            ok = v == m.value or (
                starts_with_at(v, 0, m.value)
                and v.byte_length() > m.value.byte_length()
                and v.as_bytes()[m.value.byte_length()] == 45
            )
        elif m.op == ATTR_PREFIX:
            ok = m.value.byte_length() > 0 and starts_with_at(v, 0, m.value)
        elif m.op == ATTR_SUFFIX:
            ok = m.value.byte_length() > 0 and v.byte_length() >= m.value.byte_length() and starts_with_at(
                v, v.byte_length() - m.value.byte_length(), m.value
            )
        else:
            ok = m.value.byte_length() > 0 and _contains(v, m.value)
        if not ok:
            return False
    if c.first_child and _prev_element_sibling(doc, node, budget) != NO_NODE:
        return False
    if c.last_child and _next_element_sibling(doc, node, budget) != NO_NODE:
        return False
    return True


def _contains(hay: String, needle: String) -> Bool:
    var h = hay.as_bytes()
    var n = needle.as_bytes()
    if len(n) == 0:
        return True
    var i = 0
    while i + len(n) <= len(h):
        if starts_with_at(hay, i, needle):
            return True
        i += 1
    return False


def _matches_compound(
    doc: XmlDoc, node: NodeId, c: CompoundSelector, mut budget: CompileBudget
) raises -> Bool:
    if c.unsupported:
        return False
    var tag = doc.element_tag(node)
    if not tag[0]:
        return False
    if c.has_tag and tag[2] != c.tag:
        return False
    var has_id = False
    var id = String("")
    if len(c.ids) > 0:
        var v = doc.attr(node, "id")
        if not v:
            return False
        has_id = True
        id = v.value()
    var has_class = False
    var class_ = String("")
    if len(c.classes) > 0:
        var v = doc.attr(node, "class")
        if not v:
            return False
        has_class = True
        class_ = v.value()
    return _matches_compound_tail(doc, node, has_id, id, has_class, class_, c, budget)


def _matches_compound_with_key(
    doc: XmlDoc,
    node: NodeId,
    key: ElementKey,
    c: CompoundSelector,
    mut budget: CompileBudget,
) raises -> Bool:
    if c.unsupported:
        return False
    if c.has_tag and key.tag != c.tag:
        return False
    return _matches_compound_tail(doc, node, key.has_id, key.id, key.has_class, key.class_, c, budget)


def _test_candidate(
    doc: XmlDoc,
    combinators: List[Int],
    part: CompoundSelector,
    p_idx: Int,
    cand_anc_idx: Int,
    cand: NodeId,
    ancestors: List[NodeId],
    failed: FailedMemo,
    mut stack: List[_MatchFrame],
    mut budget: CompileBudget,
) raises -> Bool:
    if p_idx > 0 and _memo_contains(failed, p_idx - 1, cand_anc_idx, cand, combinators[p_idx - 1], ancestors):
        return False
    budget.charge_css_work(1)
    if not _matches_compound(doc, cand, part, budget):
        return False
    if p_idx == 0:
        return True
    stack.append(_MatchFrame(0, p_idx - 1, cand_anc_idx, cand))
    return False


def _matches_single(
    doc: XmlDoc,
    part: CompoundSelector,
    comb: Int,
    ancestors: List[NodeId],
    elem: NodeId,
    mut budget: CompileBudget,
) raises -> Bool:
    var anc_idx = len(ancestors) - 1
    if comb == COMB_CHILD:
        if anc_idx < 1:
            return False
        budget.charge_css_work(1)
        return _matches_compound(doc, ancestors[anc_idx - 1], part, budget)
    if comb == COMB_DESCENDANT:
        var idx = anc_idx
        while idx > 0:
            idx -= 1
            budget.charge_css_work(1)
            if _matches_compound(doc, ancestors[idx], part, budget):
                return True
        return False
    if comb == COMB_ADJACENT:
        var prev = _prev_element_sibling(doc, elem, budget)
        if prev == NO_NODE:
            return False
        budget.charge_css_work(1)
        return _matches_compound(doc, prev, part, budget)
    var cur = _prev_element_sibling(doc, elem, budget)
    while cur != NO_NODE:
        budget.charge_css_work(1)
        if _matches_compound(doc, cur, part, budget):
            return True
        cur = _prev_element_sibling(doc, cur, budget)
    return False


def _matches_memoized(
    doc: XmlDoc,
    parts: List[CompoundSelector],
    combinators: List[Int],
    ancestors: List[NodeId],
    elem: NodeId,
    last_idx: Int,
    mut budget: CompileBudget,
) raises -> Bool:
    var stack = List[_MatchFrame]()
    stack.append(_MatchFrame(0, last_idx - 1, len(ancestors) - 1, elem))
    var failed = FailedMemo()
    while len(stack) > 0:
        var frame = stack.pop()
        if frame.kind == 1:
            _memo_mark(failed, frame.p, frame.anc, frame.node, combinators[frame.p], ancestors)
            continue
        var p_idx = frame.p
        var anc_idx = frame.anc
        var right_node = frame.node
        var comb = combinators[p_idx]
        if p_idx + 1 < last_idx and _memo_contains(failed, p_idx, anc_idx, right_node, comb, ancestors):
            continue
        if p_idx > 0 and p_idx + 1 < last_idx:
            stack.append(_MatchFrame(1, p_idx, anc_idx, right_node))
        var part = parts[p_idx].copy()
        if comb == COMB_CHILD:
            if anc_idx >= 1:
                var parent_idx = anc_idx - 1
                var parent = ancestors[parent_idx]
                if _test_candidate(doc, combinators, part, p_idx, parent_idx, parent, ancestors, failed, stack, budget):
                    return True
        elif comb == COMB_DESCENDANT:
            var idx = anc_idx
            while idx > 0:
                idx -= 1
                var cand = ancestors[idx]
                if _test_candidate(doc, combinators, part, p_idx, idx, cand, ancestors, failed, stack, budget):
                    return True
                if _memo_contains(failed, p_idx, idx, cand, comb, ancestors):
                    break
        elif comb == COMB_ADJACENT:
            var prev = _prev_element_sibling(doc, right_node, budget)
            if prev != NO_NODE:
                if _test_candidate(doc, combinators, part, p_idx, anc_idx, prev, ancestors, failed, stack, budget):
                    return True
        else:
            var cur = _prev_element_sibling(doc, right_node, budget)
            while cur != NO_NODE:
                if _test_candidate(doc, combinators, part, p_idx, anc_idx, cur, ancestors, failed, stack, budget):
                    return True
                if _memo_contains(failed, p_idx, anc_idx, cur, comb, ancestors):
                    break
                cur = _prev_element_sibling(doc, cur, budget)
        if p_idx == 0:
            _memo_mark(failed, 0, anc_idx, right_node, comb, ancestors)
    return False


def selector_matches(
    sel: Selector,
    doc: XmlDoc,
    ancestors: List[NodeId],
    target: ElementKey,
    mut budget: CompileBudget,
) raises -> Bool:
    if len(ancestors) == 0:
        return False
    var elem = ancestors[len(ancestors) - 1]
    var last_idx = len(sel.parts) - 1
    budget.charge_css_work(1)
    if not _matches_compound_with_key(doc, elem, target, sel.parts[last_idx], budget):
        return False
    if last_idx == 0:
        return True
    if last_idx == 1:
        return _matches_single(doc, sel.parts[0], sel.combinators[0], ancestors, elem, budget)
    return _matches_memoized(doc, sel.parts, sel.combinators, ancestors, elem, last_idx, budget)
